import Foundation
import Darwin

/// Watches both the inode and its parent so atomic replacement is observed too.
final class FileChangeMonitor {
    var onChange: ((URL?) -> Void)?
    private var sources: [DispatchSourceFileSystemObject] = []
    private var work: DispatchWorkItem?
    private var fileDescriptor: Int32 = -1
    private var url: URL?

    func watch(_ url: URL?) {
        stop()
        self.url = url
        guard let url else { return }
        for path in [url.path, url.deletingLastPathComponent().path] {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            if path == url.path { fileDescriptor = fd }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .attrib, .extend], queue: .main)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(fd) }
            sources.append(source); source.resume()
        }
    }

    func stop() {
        work?.cancel(); work = nil
        sources.forEach { $0.cancel() }; sources.removeAll()
        fileDescriptor = -1; url = nil
    }
    deinit { stop() }

    private func schedule() {
        work?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let oldURL = self.url else { return }
            var moved: URL?
            if self.fileDescriptor >= 0 {
                var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                if fcntl(self.fileDescriptor, F_GETPATH, &buffer) == 0 {
                    let candidate = URL(fileURLWithPath: String(cString: buffer)).standardizedFileURL
                    if candidate != oldURL.standardizedFileURL, FileManager.default.fileExists(atPath: candidate.path) { moved = candidate }
                }
            }
            self.watch(moved ?? oldURL)
            self.onChange?(moved)
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
    }
}
