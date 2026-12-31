import Foundation
import ZapretMacKit

// ZapretMacHelper, the root helper for Transparent mode. launchd starts it
// from Contents/Library/LaunchDaemons/com.gorlev.zapretmac.helper.plist
// once the person approves it in System Settings > Login Items.
//
//   ZapretMacHelper                     run as the XPC daemon (launchd only)
//   ZapretMacHelper --client <code hash>  the daemon of a downloaded copy, installed by LocalHelper's
//                                       script; trusts only the app with that hash (launchd only)
//   ZapretMacHelper --print-rules <port> [--block-quic]
//                                       print the pf anchor and tpws command it would use, then exit
//   ZapretMacHelper --validate <args…>   check tpws arguments like the daemon does; exit 0 if allowed
//   ZapretMacHelper --check-stop         stop itself like launchd does, print "stopped"; changes nothing
//   ZapretMacHelper --requirement [code hash]
//                                       print the code requirement it puts on clients

/// Runs the action when launchd stops the helper, then exits. The handler runs
/// off the main thread: without @Sendable it belongs to the main actor and crashes there.
func onTerminate(_ action: @escaping @Sendable () -> Void) -> any DispatchSourceSignal {
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    source.setEventHandler { @Sendable in
        action()
        exit(0)
    }
    source.resume()
    return source
}

let args = Array(CommandLine.arguments.dropFirst())
var requirement = Signing.teamID().flatMap { ClientRequirement.string(teamID: $0) }

switch args.first {
case "--print-rules":
    guard args.count == 2 || (args.count == 3 && args[2] == "--block-quic"), let port = Int(args[1]), (1024...65535).contains(port) else {
        print("usage: ZapretMacHelper --print-rules <port 1024-65535> [--block-quic]")
        exit(2)
    }
    print("anchor: \(HelperInfo.anchor)")
    print(PFRules.anchorText(port: port, blockQUIC: args.count == 3), terminator: "")
    print("tpws: \(Paths.tpws.path) \(Transparent.fixedArguments(port: port).joined(separator: " "))")
    exit(0)
case "--validate":
    let folders = HelperArguments.allowedFolders(home: NSHomeDirectory())
    if let problem = HelperArguments.problem(in: Array(args.dropFirst()), allowedFolders: folders) {
        print("refused: \(problem)")
        exit(1)
    }
    print("allowed")
    exit(0)
case "--check-stop":
    let source = onTerminate { print("stopped") }
    kill(getpid(), SIGTERM)
    withExtendedLifetime(source) { dispatchMain() }
case "--requirement":
    if args.count == 2 { requirement = ClientRequirement.string(codeHash: args[1]) }
    if let requirement {
        print(requirement)
        exit(0)
    }
    print(args.count == 2 ? "not a code hash" : "no team: the helper is not signed with a team certificate")
    exit(1)
case LocalHelper.clientFlag:
    // Only from the folder that root alone can change, with a well-formed hash.
    guard args.count == 2, Paths.isLocal, let pinned = ClientRequirement.string(codeHash: args[1]) else {
        print("--client works only for the installed helper")
        exit(2)
    }
    requirement = pinned
case .some(let other):
    print("unknown option \(other)")
    exit(2)
case nil:
    break
}

guard getuid() == 0 else {
    print("ZapretMacHelper runs as a launchd daemon. Use --print-rules or --validate to test it.")
    exit(1)
}

// A crash or reboot can leave our anchor behind: flush it first, always.
Transparent.shared.recoverAtLaunch()

// Stopped by launchd (removed, updated, or the Mac shuts down): take the rules
// away first. Rules without tpws would stop the web.
let terminated = onTerminate { Transparent.shared.cleanUp(reason: "the helper was stopped") }

let delegate = ListenerDelegate(requirement: requirement)
let listener = NSXPCListener(machServiceName: Paths.serviceName)
listener.delegate = delegate
listener.resume()
log.info("helper ready, protocol \(HelperInfo.protocolVersion)")
dispatchMain()
