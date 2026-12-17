import AppKit
import PickerCore

// H-10: the resolve mode comes first, before the environment's event line, and never starts NSApplication.
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "--resolve" {
  let result = ResolveCommand.run(
    arguments: Array(CommandLine.arguments.dropFirst(2)), environment: AppEnvironment.current())
  if let message = result.diagnostic {
    FileHandle.standardError.write(Data((message + "\n").utf8))
  }
  if let line = result.output { print(line) }
  exit(result.status)
}

let environment = AppEnvironment.current()
let events = EventLog(folder: environment.logFolder)
if let started = ProcessStart.kernelStartTime() {
  events.writeProcessStarted(pid: Int(getpid()), kernelStart: started)
}

MainActor.assumeIsolated {
  let application = NSApplication.shared
  let delegate = AppDelegate(environment: environment, events: events)
  application.delegate = delegate
  application.setActivationPolicy(.accessory)
  application.run()
}
