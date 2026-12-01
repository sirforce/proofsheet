import CoreServices
import Foundation

/// Watches a folder tree for changes from any source (spec §19.1 "Live tree").
///
/// File-system events rather than `NSFilePresenter`: a folder presenter hears only coordinated
/// writes, and git, Terminal and most command-line tools don't coordinate (docs/DECISIONS.md).
@MainActor
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: @MainActor () -> Void
    private let onGitChange: (@MainActor () -> Void)?

    /// `onGitChange`: the repository's index, HEAD or refs changed (git status, spec §21.4), when
    /// `.git` is inside the watched folder.
    init(url: URL, onChange: @escaping @MainActor () -> Void, onGitChange: (@MainActor () -> Void)? = nil) {
        self.onChange = onChange
        self.onGitChange = onGitChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            // Changes inside .git (every git command) don't change the tree.
            let changed = Array((unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []).prefix(count))
            let tree = changed.contains { !$0.contains("/.git/") && !$0.hasSuffix("/.git") }
            let git = changed.contains { $0.hasSuffix("/.git/index") || $0.hasSuffix("/.git/HEAD") || $0.contains("/.git/refs/") || $0.hasSuffix("/.git/packed-refs") }
            guard tree || git else { return }
            MainActor.assumeIsolated {
                let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
                if tree { watcher.onChange() } else { watcher.onGitChange?() }
            }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [url.path(percentEncoded: false)] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    isolated deinit { stop() }
}
