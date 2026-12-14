import Foundation

/// 时间与金额格式化。
///
/// 全部使用本地时间串 'YYYY-MM-DDTHH:mm'，与 Web 版 `src/app/util.js` 口径一致
/// （Web 版同样用本地时间字符串，不带时区）。
enum Format {

    static let businessCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    private static let localPattern = #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,3})?)?$"#
    private static let dayPattern = #"^\d{4}-\d{2}-\d{2}$"#

    private static let localFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = businessCalendar
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = businessCalendar
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// 日期串解析很贵（会进 ICU），且同一批 `appt` / `paidAt` 在每次页面刷新、切换标签页时都会被反复解析。
    /// 用线程安全的 NSCache 缓存已经解析成功的结果，避免切页时成百上千次 DateFormatter 调用。
    private static let localParseCache: NSCache<NSString, NSDate> = {
        let cache = NSCache<NSString, NSDate>()
        cache.countLimit = 512
        return cache
    }()
    private static let dayParseCache: NSCache<NSString, NSDate> = {
        let cache = NSCache<NSString, NSDate>()
        cache.countLimit = 512
        return cache
    }()

    /// 解析 'YYYY-MM-DDTHH:mm'，可带 0-59 秒与 1-3 位毫秒；非法返回 nil。
    static func parseLocal(_ value: String?) -> Date? {
        guard let value else { return nil }
        let cacheKey = value as NSString
        if let cached = localParseCache.object(forKey: cacheKey) { return cached as Date }
        guard value.range(of: localPattern, options: .regularExpression) == value.startIndex..<value.endIndex else {
            return nil
        }
        let head = String(value.prefix(16))
        guard let date = localFormatter.date(from: head) else { return nil }
        let local = businessCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let dateParts = String(head.prefix(10)).split(separator: "-")
        let timePart = String(head.suffix(5))
        guard dateParts.count == 3,
              let year = Int(dateParts[0]), let month = Int(dateParts[1]), let day = Int(dateParts[2]),
              let hour = Int(timePart.prefix(2)), let minute = Int(timePart.suffix(2)),
              local.year == year, local.month == month, local.day == day,
              local.hour == hour, local.minute == minute
        else { return nil }
        let suffix = value.dropFirst(16)
        if suffix.isEmpty {
            localParseCache.setObject(date as NSDate, forKey: cacheKey)
            return date
        }
        let secondsText = String(suffix.dropFirst().prefix(2))
        guard let seconds = Int(secondsText), seconds <= 59 else { return nil }
        let fractionText = suffix.count > 3 ? String(suffix.dropFirst(4)) : ""
        let milliseconds = fractionText.isEmpty ? 0 : Int(fractionText.padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0
        let result = date.addingTimeInterval(Double(seconds) + Double(milliseconds) / 1000)
        localParseCache.setObject(result as NSDate, forKey: cacheKey)
        return result
    }

    /// 解析 'YYYY-MM-DD'
    static func parseDay(_ value: String?) -> Date? {
        guard let value else { return nil }
        let cacheKey = value as NSString
        if let cached = dayParseCache.object(forKey: cacheKey) { return cached as Date }
        guard value.range(of: dayPattern, options: .regularExpression) == value.startIndex..<value.endIndex,
              let date = dayFormatter.date(from: value) else { return nil }
        let parts = value.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
            return nil
        }
        let local = businessCalendar.dateComponents([.year, .month, .day], from: date)
        guard local.year == year, local.month == month, local.day == day else { return nil }
        dayParseCache.setObject(date as NSDate, forKey: cacheKey)
        return date
    }

    /// 'YYYY-MM-DDTHH:mm' → Date
    static func date(fromLocal value: String) -> Date? { parseLocal(value) }

    /// Date → 'YYYY-MM-DDTHH:mm'
    static func localString(_ date: Date) -> String { localFormatter.string(from: date) }

    /// Date → 'YYYY-MM-DD'
    static func dayString(_ date: Date) -> String { dayFormatter.string(from: date) }

    /// Date → ISO8601（备份文件的 exportedAt 用）
    static func isoString(_ date: Date = Date()) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// 今天的 'YYYY-MM-DD'
    static func today(_ date: Date = Date()) -> String { dayString(date) }

    /// 'YYYY-MM-DDTHH:mm' → 'M-DD'
    static func fmtD(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "—" }
        guard let date = parseLocal(value) ?? parseDay(value) else { return "—" }
        let parts = businessCalendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)-\(Logic.pad(parts.day ?? 0))"
    }

    /// 'YYYY-MM-DDTHH:mm' → 'HH:mm'
    static func fmtHM(_ value: String?) -> String {
        guard let value, parseLocal(value) != nil else { return "—" }
        return String(value[value.index(value.startIndex, offsetBy: 11)..<value.index(value.startIndex, offsetBy: 16)])
    }

    /// 'YYYY-MM-DDTHH:mm' → 'M-DD HH:mm'
    static func fmtDT(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "—" }
        return "\(fmtD(value)) \(fmtHM(value))"
    }

    /// 金额展示：隐私模式下一律打码
    static func fmtMoney(_ value: Double, masked: Bool) -> String {
        if masked { return "¥✱✱✱" }
        return "¥" + moneyText(value)
    }

    /// 金额格式化器。NumberFormatter 初始化很贵，页面每次刷新又会格式化几十次金额；复用同一个只读实例。
    private static let moneyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        formatter.usesGroupingSeparator = true
        return formatter
    }()

    /// 金额本体（不带符号）
    static func moneyText(_ value: Double) -> String {
        moneyFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// 轴刻度用的紧凑金额：12800 → 1.28万
    static func compactMoney(_ value: Double) -> String {
        if abs(value) >= 10000 {
            var text = String(format: "%.2f", value / 10000)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text + "万"
        }
        return moneyText(value)
    }

    private static let dowNames = ["一", "二", "三", "四", "五", "六", "日"]

    /// 'YYYY-MM-DD' → 星期几（周一为 1）
    static func dowOf(_ value: String) -> String {
        guard let date = parseDay(value) ?? parseLocal(value) else { return "" }
        let weekday = businessCalendar.component(.weekday, from: date)
        return dowNames[(weekday + 5) % 7]
    }

    /// 完整日期 + 星期 + 今天/明天/后天/N 天后
    static func relativeDayLabel(_ value: String, baseDay: String = today()) -> String {
        guard value.count == 10, baseDay.count == 10,
              let target = parseDay(value), let base = parseDay(baseDay) else { return "" }
        let days = businessCalendar.dateComponents([.day],
                                                   from: businessCalendar.startOfDay(for: base),
                                                   to: businessCalendar.startOfDay(for: target)).day ?? 0
        let relative: String
        switch days {
        case 0: relative = "今天"
        case 1: relative = "明天"
        case 2: relative = "后天"
        case -1: relative = "昨天"
        case -2: relative = "前天"
        case let d where d > 2: relative = "\(d) 天后"
        case let d where d < -2: relative = "\(-d) 天前"
        default: relative = ""
        }
        return "\(value) 周\(dowOf(value)) · \(relative)"
    }

    /// 日期加减，返回 'YYYY-MM-DD'
    static func dayOffset(_ days: Int, from date: Date = Date()) -> String {
        let calendar = businessCalendar
        let shifted = calendar.date(byAdding: .day, value: days, to: date) ?? date
        return dayString(shifted)
    }

    /// 'YYYY-MM-DDTHH:mm' 加减天数
    static func localOffset(_ days: Int, hourMinute: String, from date: Date = Date()) -> String {
        let calendar = businessCalendar
        let shifted = calendar.date(byAdding: .day, value: days, to: date) ?? date
        let parts = hourMinute.split(separator: ":")
        let hour = parts.first.flatMap { Int($0) } ?? 10
        let minute = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        var components = businessCalendar.dateComponents([.year, .month, .day], from: shifted)
        components.hour = hour
        components.minute = minute
        let result = calendar.date(from: components) ?? shifted
        return localString(result)
    }

    /// 金额四舍五入到分（与 Web 版 Math.round(x*100)/100 同口径）
    static func round2(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    // MARK: - 联系方式

    /// 电话片段：可选的 `+` 开头，中间允许空格和连字符；前后不能紧挨别的数字、字母或 `*`。
    private static let phonePattern = #"(?<![0-9A-Za-z*])\+?[0-9][0-9 -]{3,}[0-9](?![0-9A-Za-z*])"#

    /// 从联系方式里找出看起来是电话号码的片段（手机号、座机；允许用空格 / 连字符分段）。
    ///
    /// 联系方式是自由填写的（「店长 / 电话」），这里只认 5–20 位数字的串，更短的当成普通文字；
    /// 紧挨字母的（订单编号之类）和带 `*` 的打码号码（演示数据里的 `138****2043`）都不算。
    static func phoneNumbers(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: phonePattern) else { return [] }
        let source = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: source.length)).compactMap { match in
            let found = source.substring(with: match.range)
            let digits = found.filter { $0.isASCII && $0.isNumber }.count
            return (5...20).contains(digits) ? found : nil
        }
    }

    /// 拨号链接：去掉分段用的空格和连字符。
    static func dialURL(for number: String) -> URL? {
        let digits = number.filter { $0 == "+" || ($0.isASCII && $0.isNumber) }
        return URL(string: "tel:\(digits)")
    }
}
