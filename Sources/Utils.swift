import SwiftUI
import AppKit
import CoreServices
import Security
import Quartz
import QuickLookThumbnailing
import UniformTypeIdentifiers
import CryptoKit
import ServiceManagement
import UserNotifications
import Vision

// MARK: - 工具

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
let dayFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy/MM/dd"
    return f
}()
let timeFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy/MM/dd HH:mm"
    return f
}()

func bytes(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

func tilde(_ path: String) -> String {
    path.hasPrefix(home.path) ? "~" + String(path.dropFirst(home.path.count)) : path
}

func isDir(_ u: URL) -> Bool {
    (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
}

func modDate(_ u: URL) -> Date? {
    (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
}

func kids(_ u: URL, hidden: Bool = true) -> [URL] {
    let opt: FileManager.DirectoryEnumerationOptions = hidden ? [] : [.skipsHiddenFiles]
    return (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: opt)) ?? []
}

func fileSize(_ u: URL) -> Int64 {
    let r = try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
    return Int64(r?.totalFileAllocatedSize ?? r?.fileAllocatedSize ?? 0)
}

func sizeOf(_ u: URL) -> Int64 {
    if !isDir(u) { return fileSize(u) }
    let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
    guard let e = fm.enumerator(at: u, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
    var total: Int64 = 0
    for case let f as URL in e {
        let r = try? f.resourceValues(forKeys: Set(keys))
        if r?.isRegularFile == true {
            total += Int64(r?.totalFileAllocatedSize ?? r?.fileAllocatedSize ?? 0)
        }
    }
    return total
}

func daysSince(_ d: Date) -> Int {
    Int(Date().timeIntervalSince(d) / 86400)
}

func lastUsed(_ u: URL) -> Date? {
    guard let md = MDItemCreateWithURL(nil, u as CFURL) else { return nil }
    return MDItemCopyAttribute(md, kMDItemLastUsedDate) as? Date
}

/// free 含系統可回收的空間；purge 是其中可回收的部分，大多是本機快照與系統快取
func diskInfo() -> (total: Int64, free: Int64, purge: Int64) {
    let r = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                               .volumeAvailableCapacityForImportantUsageKey])
    let free = r?.volumeAvailableCapacityForImportantUsage ?? 0
    let real = Int64(r?.volumeAvailableCapacity ?? 0)
    return (Int64(r?.volumeTotalCapacity ?? 0), free, max(0, free - real))
}

func hasFullDisk() -> Bool {
    (try? fm.contentsOfDirectory(atPath: home.appendingPathComponent(".Trash").path)) != nil
}

/// App 自己的資料夾：~/Library/Application Support/CleanUP
let supportDir: URL = {
    let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Library/Application Support")
    let d = base.appendingPathComponent("CleanUP")
    try? fm.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}()

func loadJSON<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
    guard let d = try? Data(contentsOf: supportDir.appendingPathComponent(name)) else { return nil }
    return try? JSONDecoder().decode(type, from: d)
}

func saveJSON<T: Encodable>(_ name: String, _ value: T) {
    guard let d = try? JSONEncoder().encode(value) else { return }
    try? d.write(to: supportDir.appendingPathComponent(name), options: .atomic)
}

/// 檔案內容在本機。iCloud 只留佔位的檔案回傳 false，讀它會觸發下載
func isLocal(_ u: URL) -> Bool {
    guard let r = try? u.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else { return true }
    if r.isUbiquitousItem != true { return true }
    return r.ubiquitousItemDownloadingStatus == .current
}

/// 圖片的畫素數，讀檔頭就好，不解碼整張圖
func pixels(_ u: URL) -> Int {
    guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
          let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return 0 }
    let w = (p[kCGImagePropertyPixelWidth] as? Int) ?? 0
    let h = (p[kCGImagePropertyPixelHeight] as? Int) ?? 0
    return w * h
}

/// 同一個實體檔案的識別：磁碟加 inode。硬連結會得到一樣的值
func inode(_ u: URL) -> String? {
    var st = stat()
    guard lstat(u.path, &st) == 0 else { return nil }
    return "\(st.st_dev):\(st.st_ino)"
}

/// APFS 上這個檔案獨佔、沒有跟複製檔共用的位元組數，也就是刪掉後真正能釋放的空間。
/// 讀不到就回傳 nil
func privateSize(_ u: URL) -> Int64? {
    var al = attrlist()
    al.bitmapcount = 5                      // ATTR_BIT_MAP_COUNT
    al.commonattr = 0x8000_0000             // ATTR_CMN_RETURNED_ATTRS
    al.forkattr = 0x0000_0008               // ATTR_CMNEXT_PRIVATESIZE
    var buf = [UInt8](repeating: 0, count: 64)
    let r = buf.withUnsafeMutableBytes { p in
        getattrlist(u.path, &al, p.baseAddress, p.count, 0x0000_0020)   // FSOPT_ATTR_CMN_EXTENDED
    }
    guard r == 0 else { return nil }
    return buf.withUnsafeBytes { raw -> Int64? in
        // 回傳格式：4 位元組總長度、20 位元組實際回傳的屬性、接著 8 位元組的 private size
        let fork = raw.loadUnaligned(fromByteOffset: 20, as: UInt32.self)
        guard fork & 0x8 != 0 else { return nil }
        return raw.loadUnaligned(fromByteOffset: 24, as: Int64.self)
    }
}

/// 執行系統指令，回傳輸出文字
/// 超過 timeout 秒沒結束就中止，避免卡住整個掃描
func shell(_ path: String, _ args: [String], timeout: Double = 30) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    timer.cancel()
    return String(data: d, encoding: .utf8) ?? ""
}

func notify(_ title: String, _ body: String) {
    let c = UNUserNotificationCenter.current()
    c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
        guard ok else { return }
        let n = UNMutableNotificationContent()
        n.title = title
        n.body = body
        c.add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil))
    }
}

/// 回傳 (簽章狀態, 是否需留意)
func signer(_ path: String) -> (String, Bool) {
    var code: SecStaticCode?
    let u = URL(fileURLWithPath: path)
    guard SecStaticCodeCreateWithPath(u as CFURL, [], &code) == errSecSuccess, let c = code else {
        return ("無法讀取", true)
    }
    let st = SecStaticCodeCheckValidity(c, [], nil)
    if st == errSecCSUnsigned { return ("未簽署", true) }
    if st != errSecSuccess { return ("簽章無效", true) }
    var info: CFDictionary?
    _ = SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
    let d = info as? [String: Any]
    if let team = d?[kSecCodeInfoTeamIdentifier as String] as? String {
        return ("已簽署 " + team, false)
    }
    let ident = (d?[kSecCodeInfoIdentifier as String] as? String) ?? ""
    let sys = ["/usr/", "/bin/", "/sbin/", "/System/"].contains { path.hasPrefix($0) }
    if sys && ident.hasPrefix("com.apple.") { return ("Apple 系統程式", false) }
    return ("臨時簽署，無開發者身分", true)
}

/// 掛載中的外接硬碟（不含開機磁碟）
func volumes() -> [URL] {
    let keys: [URLResourceKey] = [.volumeIsRootFileSystemKey, .volumeIsBrowsableKey]
    let vols = fm.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
    return vols.filter {
        let r = try? $0.resourceValues(forKeys: Set(keys))
        return r?.volumeIsRootFileSystem != true && $0.path.hasPrefix("/Volumes/")
    }
}

/// 永久刪除，連同 exFAT 硬碟留下的「._檔名」影子檔。FileManager 刪不掉時改用 rm
func hardDelete(_ u: URL) {
    let shadow = u.deletingLastPathComponent().appendingPathComponent("._" + u.lastPathComponent)
    for x in [u, shadow] where fm.fileExists(atPath: x.path) {
        if (try? fm.removeItem(at: x)) == nil {
            _ = shell("/bin/rm", ["-rf", x.path])
        }
    }
}
