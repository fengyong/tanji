import Foundation

/// 后台导出的结果：成功给 URL，失败给可直接展示的中文原因。
struct BackgroundExportOutcome: Sendable {
    let url: URL?
    let error: String?
}

/// 导出与导入。
///
/// 导出：全部写进沙盒 Documents —— 开启文件共享后，「文件」App 的「我的 iPhone → 探记」
/// 里就能直接看到带日期的 JSON / CSV / .db 文件，不需要再过系统分享面板。
/// 导入：用系统原生文件选择器（`UIDocumentPickerViewController`），默认定位到同一目录；
/// 导入前自动留一份可恢复的恢复点。
enum BackupService {

    // MARK: - 目录

    /// 导出目录 = 沙盒 Documents = 「文件」App 里的「探记」文件夹
    static func exportFolder() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// 导出到指定目录（测试用；默认写到「探记」文件夹）
    static func exportFolder(_ folder: URL?) -> URL {
        folder ?? exportFolder()
    }

    /// 今天的日期串
    static func today() -> String { Format.today() }

    /// 生成不重名的文件路径：同名时追加 -2、-3 …
    static func uniqueURL(folder: URL, baseName: String, pathExtension: String) -> URL {
        let fileManager = FileManager.default
        var candidate = folder.appendingPathComponent("\(baseName).\(pathExtension)")
        var index = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(baseName)-\(index).\(pathExtension)")
            index += 1
        }
        return candidate
    }

    // MARK: - JSON 备份

    /// 导出 JSON 备份（与混合版格式一致，旧版可直接导入）。
    @discardableResult
    static func exportJSON(_ data: AppData, folder: URL? = nil) throws -> URL {
        let document = BackupDocument(data: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let payload = try encoder.encode(document)
        let url = uniqueURL(folder: exportFolder(folder),
                            baseName: "探记-备份-\(today())",
                            pathExtension: "json")
        try payload.write(to: url, options: .atomic)
        return url
    }

    /// 导出替换前备份（不改动原数据）。
    @discardableResult
    static func exportCheckpoint(_ data: AppData, folder: URL? = nil) throws -> URL {
        let document = BackupDocument(data: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let payload = try encoder.encode(document)
        let url = uniqueURL(folder: exportFolder(folder),
                            baseName: "探记-替换前备份-\(today())",
                            pathExtension: "json")
        try payload.write(to: url, options: .atomic)
        return url
    }

    // MARK: - CSV 导出

    /// 导出 CSV（订单 + 流水，Excel/Numbers 可直接打开；带 UTF-8 BOM，中文不乱码）。
    @discardableResult
    static func exportCSV(_ data: AppData, folder: URL? = nil) throws -> URL {
        let head = ["ID", "品名/商家", "类型", "结算方式", "服务商", "组队", "账号", "地点", "到店定位", "联系方式",
                    "总价", "定金", "预约时间", "实际拍摄", "提审时间", "副片发出", "正片发出", "出片要求", "送审结果",
                    "发布时间", "工作状态", "收款状态", "待收金额", "欠款天数", "催收备忘", "催收次数", "最近催收",
                    "预计到账", "备注"]
        var lines = [head.map(quote).joined(separator: ",")]
        for order in data.orders {
            let account = data.accounts.first { $0.id == order.accountId }
            let fields: [String] = [
                String(order.id), order.store, order.cat,
                order.settleVia == "douyin" ? "抖音商单" : "私收",
                order.channel, order.partner, account?.name ?? "",
                order.location, GeoStore.label(order.gpsPlace), order.contact,
                Format.moneyText(order.price), Format.moneyText(order.deposit),
                order.appt, order.shotAt ?? "", order.submittedAt ?? "", order.shortAt ?? "", order.longAt ?? "",
                [Logic.needMain(order) ? "正片" : "", Logic.needSub(order) ? "副片" : ""].filter { !$0.isEmpty }.joined(separator: "+"),
                order.reviewResult.isEmpty ? "" : (order.reviewResult == "pass" ? "送审合格" : "送审不合格"),
                order.publishedAt ?? "",
                Logic.workOf(order),
                Logic.payOf(order, payments: data.payments),
                Format.moneyText(Logic.owedOf(order, payments: data.payments)),
                String(Logic.overdueDays(order, payments: data.payments)),
                order.remindAt ?? "",
                String(Logic.remindCount(order)),
                Logic.lastRemind(order).map { Format.fmtD($0.at) } ?? "",
                order.expectPayAt ?? "",
                order.note
            ]
            lines.append(fields.map(quote).joined(separator: ","))
        }
        lines.append("")
        lines.append("")
        let paymentHead = ["序号", "订单ID", "商家", "类型", "金额", "到账时间", "收款方式"]
        lines.append(paymentHead.map(quote).joined(separator: ","))
        for (index, payment) in data.payments.enumerated() {
            let store = data.orders.first { $0.id == payment.oid }?.store ?? ""
            let fields = [String(index + 1), String(payment.oid), store, payment.kind,
                          Format.moneyText(payment.amount), payment.at, payment.method]
            lines.append(fields.map(quote).joined(separator: ","))
        }
        let text = lines.joined(separator: "\n")
        let url = uniqueURL(folder: exportFolder(folder),
                            baseName: "探记-导出-\(today())",
                            pathExtension: "csv")
        try Data(("\u{FEFF}" + text).utf8).write(to: url, options: .atomic)
        return url
    }

    /// 导出放到后台线程做（备份里带缩略图时数据量不小，主线程同步编码 + 写盘会卡界面）。
    /// 返回 nil = 成功；返回非 nil = 失败原因（可直接给用户看）。
    static func exportInBackground(_ data: AppData, folder: URL? = nil, csv: Bool = false) async -> String? {
        await exportInBackgroundOutcome(data, folder: folder, csv: csv).error
    }

    /// 后台导出并拿到落盘 URL，给需要在设置页显示文件名的调用方用。
    static func exportInBackgroundOutcome(_ data: AppData,
                                          folder: URL? = nil,
                                          csv: Bool = false) async -> BackgroundExportOutcome {
        await Task.detached(priority: .userInitiated) {
            do {
                let url = try csv ? exportCSV(data, folder: folder) : exportJSON(data, folder: folder)
                return BackgroundExportOutcome(url: url, error: nil)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                return BackgroundExportOutcome(url: nil, error: message)
            }
        }.value
    }

    private static func quote(_ value: String) -> String {
        let text = value
        // 与 Web 版同口径：前导空白后紧跟 = + @ - 的值要补一个单引号，避免被表格软件当成公式
        let trimmed = text.drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        let needsPrefix = trimmed.first.map { "=+@-".contains($0) } ?? false
        let body = needsPrefix ? "'" + text : text
        return "\"\(body.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    // MARK: - SQLite 导出

    /// 导出完整数据库存档（.db）。
    @discardableResult
    static func exportSQLite(store: DataStore = .shared) throws -> URL {
        try store.open()
        let source = store.databaseURL
        let url = uniqueURL(folder: exportFolder(),
                            baseName: "探记-\(today())",
                            pathExtension: "db")
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    // MARK: - 导入

    /// 读取用户选中的备份文件并校验（不落库）。
    static func loadImport(from url: URL, fallbackMedalRules: MedalRules = .standard) throws -> AppData {
        try loadImportDetailed(from: url, fallbackMedalRules: fallbackMedalRules).data
    }

    static func loadImportDetailed(from url: URL, fallbackMedalRules: MedalRules = .standard) throws -> ParsedBackup {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= 10 * 1024 * 1024 else {
            throw BackupError.invalid("备份文件不能超过 10 MB")
        }
        let data = try Data(contentsOf: url)
        var parsed = try BackupValidator.parseDetailed(data)
        try verifyPaymentsConsistency(parsed.data)
        // 旧备份没有门槛配置：沿用当前配置，而不是回落默认值（与混合版同口径）。
        if !parsed.hasMedalRules {
            parsed.data.medalRules = fallbackMedalRules
        }
        return parsed
    }

    /// 导入前的流水一致性自检：每期流水可分批，但总额不能超过应收，也不能出现零/负金额。
    static func verifyPaymentsConsistency(_ state: AppData) throws {
        for order in state.orders {
            let checks: [(kind: String, expected: Double)] = [
                ("定金", order.deposit),
                ("尾款", order.price - order.deposit)
            ]
            for check in checks {
                let entries = state.payments.filter { $0.oid == order.id && $0.kind == check.kind }
                if entries.isEmpty { continue }
                var total = 0
                var invalid = false
                for entry in entries {
                    guard let cents = Logic.moneyCents(entry.amount), cents > 0 else {
                        invalid = true
                        break
                    }
                    let (sum, overflow) = total.addingReportingOverflow(cents)
                    if overflow {
                        invalid = true
                        break
                    }
                    total = sum
                }
                guard !invalid, let expected = Logic.moneyCents(check.expected), total <= expected else {
                    throw BackupError.invalid("订单「\(order.store)」的\(check.kind)流水与已收状态不一致，请先核对备份")
                }
            }
        }
    }
}

/// 备份文件（与混合版 `backupDocument()` 的结构一致）。
struct BackupDocument: Encodable {
    var app = "探记 TanJi"
    var version = "0.6"
    var exportedAt: String
    var threshold: Int
    var notifyEnabled: Bool
    var accounts: [Account]
    var providers: [String]
    /// 勋章门槛：与混合版同字段名，混合版能直接读。
    var medalRules: MedalRules
    var orders: [Order]
    var payments: [Payment]

    init(data: AppData) {
        exportedAt = Format.isoString()
        threshold = data.threshold
        notifyEnabled = data.notifyEnabled
        accounts = data.accounts
        providers = data.providers
        medalRules = data.medalRules
        orders = data.orders
        payments = data.payments
    }
}
