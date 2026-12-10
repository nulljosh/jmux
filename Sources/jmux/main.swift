import AppKit

// Started from a script with `&`, jmux inherits SIGINT and SIGQUIT as ignored, and bash hands that on to
// everything it runs, so ^C would never stop a command. Panes should start with the defaults.
signal(SIGINT, SIG_DFL)
signal(SIGQUIT, SIG_DFL)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(ProcessInfo.processInfo.environment["JMUX_QA"] == nil ? .regular : .accessory)
app.run()
