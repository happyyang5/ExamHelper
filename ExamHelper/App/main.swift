import UIKit
import Foundation

let ehArgs = CommandLine.arguments
if ehArgs.count > 1 {
    switch ehArgs[1] {
    case "-hud":
        eh_run_hud_main(Int32(CommandLine.argc), CommandLine.unsafeArgv)
        exit(0)
    case "-watch":
        eh_run_watchdog()
        exit(0)
    case "-exit":
        eh_exit_hud()
        exit(0)
    case "-check":
        exit(eh_is_hud_running() != 0 ? 1 : 0)
    default:
        break
    }
}

_ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
