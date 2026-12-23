import CoreServices
import Foundation

/// FSEvents watcher over a set of folders. Coalesces bursts (atomic writes produce
/// create/rename pairs) and calls `onChange` on the main actor ~0.2 s after the last event.
@MainActor
final class FileWatcher {
    private var stream: FSEventStreamRef?
    private var pending: Task<Void, Never>?
    private let onChange: () -> Void
    private let debounce: Duration

    init(debounce: Duration = .milliseconds(200), onChange: @escaping () -> Void) {
        self.debounce = debounce; self.onChange = onChange
    }

    func watch(_ urls: [URL]) {
        stop()
        guard !urls.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let w = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { w.eventArrived() }   // stream is on the main queue
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagIgnoreSelf)   // the store refreshes after its own changes
        guard let s = FSEventStreamCreate(nil, callback, &ctx, urls.map(\.path) as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }

    func stop() {
        pending?.cancel(); pending = nil
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        stream = nil
    }

    private func eventArrived() {
        pending?.cancel()
        pending = Task { @MainActor [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled, let self else { return }
            self.onChange()
        }
    }
}
