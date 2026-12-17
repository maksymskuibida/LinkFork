import Foundation

/// C-9: runs each link from arrival to its one decision, one picker at a time.
@MainActor
public final class LinkCoordinator {
  private struct Queued {
    let link: Link
    let seq: Int
  }

  private let chrome: ChromePort
  private let clipboard: ClipboardPort
  private let localState: LocalStatePort
  private let rulesStore: RulesPort
  private let events: EventPort
  private let presenter: PresenterPort
  let writer: RulesWriterPort?
  let system: SystemPort?
  private let pickerTimeout: Duration?
  private let loadingDelay: Duration

  private var queue: [Queued] = []
  private var nextSeq = 1
  private var running = false

  // The open picker, if any.
  private var pending: CheckedContinuation<Bool, Never>?
  private var session = 0
  private var currentSeq = 0
  private var currentLink: Link?
  // What the open picker was built from, for resolving again after a save (H-16).
  private var currentCatalog: ProfileCatalog?
  private var currentChromeFound = true
  private var timeoutTask: Task<Void, Never>?
  private var followTask: Task<Void, Never>?

  public init(
    chrome: ChromePort, clipboard: ClipboardPort, localState: LocalStatePort,
    rules: RulesPort, events: EventPort, presenter: PresenterPort,
    pickerTimeout: Duration? = nil, loadingDelay: Duration = .milliseconds(150),
    writer: RulesWriterPort? = nil, system: SystemPort? = nil
  ) {
    self.writer = writer
    self.system = system
    self.chrome = chrome
    self.clipboard = clipboard
    self.localState = localState
    self.rulesStore = rules
    self.events = events
    self.presenter = presenter
    self.pickerTimeout = pickerTimeout
    self.loadingDelay = loadingDelay
  }

  /// True only when no link is being resolved or shown and none is queued.
  public var isIdle: Bool { !running && queue.isEmpty }

  /// True when at least one link waits in the queue behind the one being run.
  public var hasQueuedLinks: Bool { !queue.isEmpty }

  public func receive(urlString: String) {
    let seq = takeSeq()
    events.write(.urlArrived, seq: seq)
    guard let link = Link(urlString: urlString) else {
      events.write(.linkRefused, seq: seq)
      return
    }
    enqueue(link, seq)
  }

  public func receive(filePath: String) {
    let seq = takeSeq()
    events.write(.urlArrived, seq: seq)
    enqueue(Link(filePath: filePath), seq)
  }

  private func takeSeq() -> Int {
    defer { nextSeq += 1 }
    return nextSeq
  }

  private func enqueue(_ link: Link, _ seq: Int) {
    queue.append(Queued(link: link, seq: seq))
    if pending != nil { presenter.updateQueueCount(queue.count) }
    pump()
  }

  // MARK: - The loop

  private func pump() {
    guard !running else { return }
    running = true
    Task { @MainActor in
      var lastStartedChrome = true
      while !queue.isEmpty {
        let item = queue.removeFirst()
        lastStartedChrome = await run(item.link, seq: item.seq)
      }
      running = false
      if !lastStartedChrome { presenter.yieldFocus() }
    }
  }

  /// Runs one link; true when the outcome started a Chrome process.
  private func run(_ link: Link, seq: Int) async -> Bool {
    let chromeFound = chrome.isChromeFound()
    let rules = rulesStore.load()
    let mayMatch: Bool
    if case .rules(let list) = rules, let host = link.ruleHost {
      mayMatch = list.contains { $0.matches(host: host, path: link.rulePath) }
    } else {
      mayMatch = false
    }

    var result: (ProfileCatalog, [String: Data])?
    let readTask = Task { @MainActor [localState] () -> Void in
      result = await localState.read()
    }

    if mayMatch {
      await readTask.value
    } else {
      await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        var done = false
        let fire = {
          if !done {
            done = true
            cont.resume()
          }
        }
        Task { @MainActor in
          await readTask.value
          fire()
        }
        Task { @MainActor [loadingDelay] in
          try? await Task.sleep(for: loadingDelay)
          fire()
        }
      }
    }

    let decide: (ProfileCatalog) -> Resolution = { [localState] catalog in
      Resolver.resolve(
        host: link.ruleHost, path: link.rulePath, rules: rules, profiles: catalog,
        chromeFound: chromeFound, isProfileFolder: { localState.isProfileFolder($0) })
    }

    if let (catalog, pictures) = result {
      let resolution = decide(catalog)
      if case .open(let directory, _) = resolution {
        events.write(.ruleMatched, seq: seq)
        return launch(.profile(directory: directory, link: link), seq: seq)
      }
      guard case .picker(let notes) = resolution else { return false }
      let model = PickerModel(
        link: link, profiles: catalog, notes: notes, queueCount: queue.count, pictures: pictures)
      return await showPicker(
        model, seq: seq, link: link, catalog: catalog, chromeFound: chromeFound,
        rowsLater: nil)
    }

    let loading = PickerModel(loadingLink: link, queueCount: queue.count, chromeFound: chromeFound)
    return await showPicker(
      loading, seq: seq, link: link, catalog: nil, chromeFound: chromeFound
    ) {
      await readTask.value
      guard let (catalog, pictures) = result else { return nil }
      guard case .picker(let notes) = decide(catalog) else { return nil }
      return (catalog, pictures, notes)
    }
  }

  // MARK: - The picker

  private func showPicker(
    _ model: PickerModel, seq: Int, link: Link, catalog: ProfileCatalog?, chromeFound: Bool,
    rowsLater: (@MainActor () async -> (ProfileCatalog, [String: Data], [PickerNote])?)?
  ) async -> Bool {
    session += 1
    let mine = session
    currentSeq = seq
    currentLink = link
    currentCatalog = catalog
    currentChromeFound = chromeFound
    let started: Bool = await withCheckedContinuation { cont in
      pending = cont
      presenter.present(
        model,
        onFirstFrame: { [weak self] in
          MainActor.assumeIsolated { self?.firstFrame(mine) }
        },
        onAction: { [weak self] action in
          MainActor.assumeIsolated { self?.finish(mine, action) }
        })
      if let rowsLater {
        followTask = Task { @MainActor [weak self] in
          guard let (catalog, pictures, notes) = await rowsLater() else { return }
          guard let self, self.session == mine, self.pending != nil else { return }
          self.currentCatalog = catalog
          self.presenter.rowsArrived(
            profiles: catalog, pictures: pictures, notes: notes, queueCount: self.queue.count)
        }
      }
    }
    return started
  }

  private func firstFrame(_ mine: Int) {
    guard session == mine, pending != nil else { return }
    events.write(.pickerShown, seq: currentSeq)
    if let timeout = pickerTimeout, timeoutTask == nil {
      timeoutTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: timeout)
        guard !Task.isCancelled else { return }
        self?.finish(mine, .close)
      }
    }
  }

  private func finish(_ mine: Int, _ action: PickerAction) {
    guard session == mine, let cont = pending, let link = currentLink else { return }
    var started = false
    switch action {
    case .nothing:
      return
    case .chooseProfile(let directory):
      started = launch(.profile(directory: directory, link: link), seq: currentSeq)
    case .incognito:
      started = launch(.incognito(link: link), seq: currentSeq)
    case .openInChrome:
      started = launch(.open(link: link), seq: currentSeq)
    case .copyLink:
      clipboard.copy(link)
    case .close:
      break
    case .openSaveRule:
      // The presenter handles it; it never reaches the coordinator (H-16).
      return
    case .grantAccess:
      system?.openAccessSettings()
      events.write(.accessSettingsOpened, seq: currentSeq)
      // System Settings comes to the front, so no focus is yielded: report "nothing owed".
      started = true
    case .saveRule(let match, let directory):
      guard let confirmed = save(match: match, directory: directory, link: link) else { return }
      started = confirmed
    }
    pending = nil
    currentLink = nil
    timeoutTask?.cancel()
    timeoutTask = nil
    followTask?.cancel()
    followTask = nil
    presenter.close()
    cont.resume(returning: started)
  }

  /// Saves a rule through the writer (D-26). Nil when the save did not settle the link (H-16);
  /// otherwise whether the launch started Chrome.
  private func save(match: String, directory: String, link: Link) -> Bool? {
    guard let writer else {
      presenter.saveFailed(.writeFailed)
      return nil
    }
    let outcome = writer.append(match: match, profile: directory, link: link)
    guard case .saved(let rules) = outcome else {
      presenter.saveFailed(outcome)
      return nil
    }
    let resolution = Resolver.resolve(
      host: link.ruleHost, path: link.rulePath, rules: rules,
      profiles: currentCatalog ?? .unreadable, chromeFound: currentChromeFound,
      isProfileFolder: { [localState] in localState.isProfileFolder($0) })
    guard case .open(let opened, _) = resolution, opened == directory else {
      presenter.saveFailed(.notConfirmed)
      return nil
    }
    events.write(.ruleSaved, seq: currentSeq)
    return launch(.profile(directory: directory, link: link), seq: currentSeq)
  }

  private func launch(_ command: LaunchCommand, seq: Int) -> Bool {
    let started = chrome.launch(command, seq: seq)
    if !started { events.write(.launchFailed, seq: seq) }
    return started
  }
}
