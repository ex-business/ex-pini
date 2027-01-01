// 只给独立工作台使用。普通 Pini、用户的技能目录和登录配置均不改写。
import AppKit
import CryptoKit
import Darwin

private let files = FileManager.default
private let home = files.homeDirectoryForCurrentUser
private let support = home.appendingPathComponent("Library/Application Support")
private let storage = support.appendingPathComponent("EX Business/Pini Browser Workspace")
// 从 Dock 重开内层应用也必须走同一预检，不能无参进入默认实例。
private let desktopID = "com.exbusiness.pini.browserdesktop"
private let helpers = Bundle.main.bundleIdentifier == desktopID
    ? Bundle.main.bundleURL.deletingLastPathComponent()
    : Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
private let desktop = helpers.appendingPathComponent("PiniBrowserDesktop.app")
private let bin = desktop.appendingPathComponent("Contents/MacOS")
private let host = helpers.appendingPathComponent("pini-workbench-host")
private let cli = helpers.appendingPathComponent("pini")
private let frontend = bin.appendingPathComponent("ex-agent-code")
private let sandbox = URL(fileURLWithPath: "/usr/bin/sandbox-exec")

private struct Problem: Error {
    let message: String
    init(_ text: String) { message = text }
}

// 仅检查技能根目录的链接本身。解析目标时不访问外部目录，否则预检也会等到系统超时。
private func targets() throws -> [String] {
    let codex = home.appendingPathComponent(".codex")
    if let custom = ProcessInfo.processInfo.environment["CODEX_HOME"], !custom.isEmpty,
       URL(fileURLWithPath: custom).standardizedFileURL.path != codex.path {
        throw Problem("当前使用自定义技能目录，无法核对隔离范围。请使用普通 Pini。")
    }
    let skills = codex.appendingPathComponent("skills")
    let prefix = home.appendingPathComponent("Documents/GitHub").path + "/"
    var paths = Set<String>()
    var info = stat()
    guard lstat(skills.path, &info) == 0 else {
        if errno == ENOENT { return [] }
        throw Problem("无法检查本机技能目录。未启动工作台。")
    }
    guard info.st_mode & S_IFMT == S_IFDIR else { throw Problem("技能根目录不是普通目录。") }
    for name in try files.contentsOfDirectory(atPath: skills.path) {
        let entry = skills.path + "/" + name
        guard lstat(entry, &info) == 0 else { throw Problem("技能目录已变化，请重新打开。") }
        if info.st_mode & S_IFMT != S_IFLNK { continue }
        let dest = try files.destinationOfSymbolicLink(atPath: entry)
        let raw = dest.hasPrefix("/") ? dest : skills.path + "/" + dest
        var pieces: [Substring] = []
        for part in raw.split(separator: "/") {
            if part == ".." { if !pieces.isEmpty { pieces.removeLast() } }
            else if part != "." { pieces.append(part) }
        }
        let path = "/" + pieces.joined(separator: "/")
        // 只处理已定位的外部技能子目录，绝不把主目录、仓库根或应用目录整体屏蔽。
        guard path.hasPrefix(prefix), path.dropFirst(prefix.count).split(separator: "/").count >= 2,
              !Bundle.main.bundlePath.hasPrefix(path + "/") else { continue }
        if path.rangeOfCharacter(from: .controlCharacters) != nil {
            throw Problem("发现无法安全展示的目录名，已取消启动。")
        }
        paths.insert(path)
    }
    guard paths.count <= 128, paths.reduce(0, { $0 + $1.utf8.count }) <= 32768 else {
        throw Problem("外部技能目录过多，无法完整核对。请使用普通 Pini。")
    }
    return paths.sorted()
}

private enum Choice: Int { case cancel = 0, start = 1, handoff = 2 }

private func confirm(_ paths: [String], active: Bool) -> Choice {
    let dialog = NSAlert()
    dialog.messageText = active ? "继续使用浏览器工作台" : "启动浏览器工作台"
    dialog.informativeText = "项目和会话单独保存，沿用本机模型登录。网页信息经你确认后写入草稿，每次操作还需单独确认。"
    if !paths.isEmpty {
        dialog.informativeText += "\n\n为避免建立会话时长时间等待，专用后台运行期间不能枚举以下 \(paths.count) 个外部目录。普通 Pini 和技能文件不受影响。"
        let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 408, height: 124))
        view.hasVerticalScroller = true
        view.borderType = .bezelBorder
        let text = NSTextView(frame: NSRect(origin: .zero, size: view.contentSize))
        text.isEditable = false
        text.isRichText = false
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 6, height: 5)
        text.autoresizingMask = [.width]
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.string = paths.map { "~" + $0.dropFirst(home.path.count) }.joined(separator: "\n\n")
        view.documentView = text
        dialog.accessoryView = view
    } else {
        dialog.informativeText += "\n\n未找到需要跳过的外部技能目录。"
    }
    dialog.addButton(withTitle: active ? "继续" : "启动专用工作台")
    dialog.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
    if active { dialog.addButton(withTitle: "安全退出后台…") }
    switch dialog.runModal() {
    case .alertFirstButtonReturn: return .start
    case .alertThirdButtonReturn where active: return .handoff
    default: return .cancel
    }
}

private func launch(_ executable: URL, _ id: String, _ paths: [String]) throws -> Process {
    let task = Process()
    var args = ["--instance-profile", id]
    if !paths.isEmpty {
        // 路径只作为参数传递，不拼入规则语法、不经 shell、不读取子目录内容。
        let filters = paths.indices.map { "(literal (param \"D\($0)\"))" }.joined(separator: " ")
        let policy = "(version 1)(allow default)(deny file-read-data \(filters))"
        let definitions = paths.indices.flatMap { ["-D", "D\($0)=\(paths[$0])"] }
        task.executableURL = sandbox
        args = definitions + ["-p", policy, executable.path] + args
    } else {
        task.executableURL = executable
    }
    task.arguments = args
    task.currentDirectoryURL = home
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try task.run()
    return task
}

private struct Instance: Codable {
    let id: UUID
    // 归属凭据分存于启动器与新建实例，不能仅凭一个 UUID 接管已有工作区。
    let ownership: UUID
    var process: String?
    var scope: String?
    var root: URL {
        support.appendingPathComponent("EX Business/Pini Instance-" + id.uuidString.lowercased())
    }
    func verify() throws {
        let marker = root.appendingPathComponent(".browser-workspace")
        guard owned(root, S_IFDIR), owned(marker, S_IFREG),
              try String(contentsOf: marker, encoding: .utf8) == ownership.uuidString else {
            throw Problem("无法确认此目录属于专用工作台，未打开任何已有项目。")
        }
    }
    // 只走 Pini 的本机受权命令。关闭时由原宿主复核窗口和任务，不得强杀或重复发出交接。
    var endpoint: URL { root.appendingPathComponent("control.json") }
    func request(_ action: String, timeout: TimeInterval) -> [String: Any]? {
        guard owned(endpoint, S_IFREG) else { return nil }
        let task = Process()
        let output = Pipe()
        task.executableURL = cli
        task.arguments = ["--endpoint", endpoint.path, action]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let limit = ProcessInfo.processInfo.systemUptime + timeout
        while task.isRunning && ProcessInfo.processInfo.systemUptime < limit {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        // 仅结束本次查询进程。交接结果不明时绝不再次调用或推断成功。
        if task.isRunning { task.terminate(); return nil }
        guard task.terminationStatus == 0,
              let data = try? output.fileHandleForReading.read(upToCount: 32768),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["ok"] as? Bool == true else { return nil }
        return json["result"] as? [String: Any]
    }
    private var idle: Bool {
        guard let status = request("automations.background.status", timeout: 3) else { return false }
        return status["busy"] as? Int == 0 && status["draining"] as? Int == 0
    }
    func offerHandoff(_ pid: pid_t, stamp: String) throws {
        guard !workspaceOpen(), owner == pid, identity(pid) == stamp,
              idle else {
            throw Problem("专用后台正在使用或状态未知。请等任务结束并关闭专用窗口后重试。")
        }
        let dialog = NSAlert()
        dialog.messageText = "安全退出专用后台？"
        dialog.informativeText = "此操作仅请求当前专用后台正常退出，保留项目和会话。更新应用、目录范围变化或启动记录不完整时，请退出后再重新打开。"
        dialog.addButton(withTitle: "取消")
        dialog.addButton(withTitle: "请求安全退出")
        guard dialog.runModal() == .alertSecondButtonReturn else { return }
        try verify()
        guard !workspaceOpen(), owner == pid, identity(pid) == stamp,
              idle,
              owner == pid, identity(pid) == stamp,
              request("automations.background.handoff", timeout: 5)?["draining"] as? Int == 1 else {
            throw Problem("未确认专用后台交接结果。请核对原窗口和任务，未自动重试。")
        }
    }
    var owner: pid_t? {
        let file = root.appendingPathComponent("project-index.lock")
        guard let line = try? String(contentsOf: file, encoding: .utf8).split(separator: "\n").first,
              let pid = pid_t(line), pid > 1, kill(pid, 0) == 0 || errno != ESRCH else { return nil }
        return pid
    }
    // 运行时在窗口关闭后仍可工作。只重新连接同一安装包、同一进程代次和同一限制范围。
    func identity(_ pid: pid_t) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        var bytes = [CChar](repeating: 0, count: 4096)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid(), proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
              String(cString: bytes) == host.path else { return nil }
        return "\(pid)-\(info.pbi_start_tvsec)-\(info.pbi_start_tvusec)"
    }
}

private func owned(_ url: URL, _ kind: mode_t) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && info.st_uid == getuid() &&
        info.st_mode & S_IFMT == kind && url.resolvingSymlinksInPath().path == url.path
}

private func workspaceOpen() -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: desktopID)
        .contains { !$0.isTerminated && $0.processIdentifier != getpid() }
}

// 启动与交接共用同一把进程锁。避免两个入口同时看到空闲并各自请求交接。
private func exclusiveAccess() throws -> Int32 {
    try files.createDirectory(at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard owned(storage, S_IFDIR) else { throw Problem("专用目录已变化。") }
    let fd = open(storage.appendingPathComponent("launch.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw Problem("无法锁定工作台的专用目录。") }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        close(fd)
        throw Problem("工作台正在启动或交接，请稍后重试。")
    }
    return fd
}

private func run() throws {
    guard !workspaceOpen() else { throw Problem("专用工作台已经打开。请返回现有窗口。") }
    let browser = desktop.appendingPathComponent("Contents/PlugIns/PiniAgentBrowser.app/Contents/MacOS/PiniAgentBrowser")
    let paths = try targets()
    // Chromium 必须保留自己的进程隔离。只给后台施加额外限制，界面目录不提供可回退的运行时。
    guard !files.fileExists(atPath: bin.appendingPathComponent("pini-runtime").path) else {
        throw Problem("工作台目录不完整或版本不匹配，请使用原始应用包。")
    }
    for item in [host, cli, helpers.appendingPathComponent("pini-runtime"), frontend, browser] + (paths.isEmpty ? [] : [sandbox]) {
        guard files.isExecutableFile(atPath: item.path), item.resolvingSymlinksInPath().path == item.path else {
            throw Problem("缺少配套程序或系统隔离工具。请使用完整的工作台应用包。")
        }
    }
    let state = storage.appendingPathComponent("instance.json")
    let first = !files.fileExists(atPath: state.path)
    guard first || (owned(storage, S_IFDIR) && owned(state, S_IFREG)) else {
        throw Problem("工作台配置不是本人的独立文件，已取消启动。")
    }
    let instance = first ? Instance(id: UUID(), ownership: UUID()) : try JSONDecoder().decode(Instance.self, from: Data(contentsOf: state))
    if !first { try instance.verify() }
    let approvedPID = instance.owner
    switch confirm(paths, active: approvedPID != nil) {
    case .cancel: return
    case .handoff:
        let fd = try exclusiveAccess()
        defer { close(fd) }
        guard !first, owned(state, S_IFREG),
              let current = try? JSONDecoder().decode(Instance.self, from: Data(contentsOf: state)),
              current.id == instance.id, current.ownership == instance.ownership,
              let pid = approvedPID, instance.owner == pid, let stamp = instance.identity(pid) else {
            throw Problem("无法核对原配套后台，未尝试退出。")
        }
        try instance.verify()
        try instance.offerHandoff(pid, stamp: stamp)
    case .start: try start(instance, paths: paths, first: first)
    }
}

// 本机确认后才建立存储并启动后台。持锁期间再次检查实例归属和完整的目录清单。
private func start(_ confirmed: Instance, paths: [String], first: Bool) throws {
    let state = storage.appendingPathComponent("instance.json")
    var instance = confirmed
    let digest = SHA256.hash(data: Data(paths.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    let fd = try exclusiveAccess()
    defer { close(fd) }
    guard !workspaceOpen(), try targets() == paths, first == !files.fileExists(atPath: state.path) else {
        throw Problem("启动范围已变化，请重新核对。")
    }
    if first {
        // mkdir 拒绝认领旧目录或软链接，即使旧项目此时没有运行。
        guard mkdir(instance.root.path, 0o700) == 0 else { throw Problem("无法新建独立项目目录。") }
        let marker = instance.root.appendingPathComponent(".browser-workspace")
        try Data(instance.ownership.uuidString.utf8).write(to: marker, options: .withoutOverwriting)
        try JSONEncoder().encode(instance).write(to: state, options: .withoutOverwriting)
    } else {
        guard owned(state, S_IFREG) else { throw Problem("专用配置已变化，请重新核对。") }
        let current = try JSONDecoder().decode(Instance.self, from: Data(contentsOf: state))
        guard current.id == instance.id, current.ownership == instance.ownership else {
            throw Problem("专用配置已变化，请重新核对。")
        }
        instance = current
    }
    try instance.verify()
    let id = instance.id.uuidString.lowercased()
    let active = instance.owner != nil
    if let pid = instance.owner {
        guard let stamp = instance.identity(pid) else {
            throw Problem("现有后台不属于本安装包。请从原工作台核对，未连接或停止其他实例。")
        }
        guard instance.process == stamp, instance.scope == digest else {
            try instance.offerHandoff(pid, stamp: stamp)
            return
        }
    } else {
        // 先等宿主持有专用实例写锁并发布桌面端点，再允许界面连接。启动失败不回退默认实例。
        let child = try launch(host, id, paths)
        let limit = ProcessInfo.processInfo.systemUptime + 20
        let endpoint = instance.root.appendingPathComponent("control.json.desktop")
        while child.isRunning && ProcessInfo.processInfo.systemUptime < limit {
            if instance.owner == child.processIdentifier && files.fileExists(atPath: endpoint.path) { break }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
        }
        guard child.isRunning, instance.owner == child.processIdentifier,
              let stamp = instance.identity(child.processIdentifier) else {
            throw Problem("未能核对专用后台。没有启动普通 Pini 或发送消息。")
        }
        instance.process = stamp
        instance.scope = digest
        try JSONEncoder().encode(instance).write(to: state, options: .atomic)
    }
    guard let pid = instance.owner, let stamp = instance.identity(pid), stamp == instance.process,
          files.fileExists(atPath: instance.root.appendingPathComponent("control.json.desktop").path) else {
        throw Problem("专用后台尚未就绪，请稍后重新打开。")
    }
    guard try targets() == paths else { throw Problem("目录清单已变化，请重新核对。") }
    let window = try launch(frontend, id, [])
    let deadline = ProcessInfo.processInfo.systemUptime + 25
    // 启动进程不代表桌面可交互。通过已注册的只读桌面命令确认 QML 响应，不保存返回的会话信息。
    var connected = false
    while window.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.35))
        guard instance.owner == pid, instance.identity(pid) == instance.process else { break }
        if instance.request("desktop.context", timeout: 2) != nil {
            connected = true
            break
        }
    }
    guard connected, window.isRunning, instance.owner == pid, instance.identity(pid) == instance.process else {
        throw Problem("无法确认专用窗口已就绪。请检查现有窗口，未重试启动。")
    }
    NSLog("Pini 浏览器工作台启动完成，实例 %@，复用后台 %d，限制目录数 %d", String(id.prefix(8)), active ? 1 : 0, paths.count)
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)
application.finishLaunching()
do {
    try run()
} catch {
    let alert = NSAlert()
    alert.messageText = "浏览器工作台未启动"
    alert.informativeText = (error as? Problem)?.message ?? "无法读取专用配置或启动配套程序。原项目和个人技能未修改。"
    alert.addButton(withTitle: "知道了")
    alert.runModal()
    exit(1)
}
