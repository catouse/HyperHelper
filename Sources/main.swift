import AppKit
import Darwin

private func openInstanceLock(for identifier: String) throws -> Int32? {
    // Xcode and Finder can supply different TMPDIRs. Use the user's Darwin directory.
    var directory = [CChar](repeating: 0, count: Int(PATH_MAX))
    let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &directory, directory.count)
    guard length > 0, length <= directory.count else { throw POSIXError(.ENOENT) }
    let url = URL(fileURLWithPath: String(cString: directory)).appendingPathComponent(identifier + ".lock")
    let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
    let error = errno
    close(fd)
    if error == EWOULDBLOCK { return nil }
    throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
}

let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    || NSClassFromString("XCTestCase") != nil
let app = NSApplication.shared
let identifier = Bundle.main.bundleIdentifier ?? "local.hyperhelper.mac"
let lockFD: Int32?
if isTestHost {
    lockFD = nil
} else {
    do {
        lockFD = try openInstanceLock(for: identifier)
    } catch {
        NSLog("HyperHelper 无法锁定键盘服务：%@", error.localizedDescription)
        exit(EXIT_FAILURE)
    }
    guard lockFD != nil else {
        if let owner = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .first(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
            if #available(macOS 14, *) {
                app.yieldActivation(to: owner)
                owner.activate(from: .current, options: [.activateAllWindows])
            } else {
                owner.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            }
        }
        exit(EXIT_SUCCESS)
    }
}

let delegate = isTestHost ? nil : AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
let terminationSource: DispatchSourceSignal? = isTestHost ? nil : DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
if let terminationSource {
    signal(SIGTERM, SIG_IGN)
    terminationSource.setEventHandler { NSApp.terminate(nil) }
    terminationSource.resume()
}
withExtendedLifetime((terminationSource, delegate)) { app.run() }
// Keep the file itself across launches so competing opens always lock the same inode.
if let lockFD { close(lockFD) }
