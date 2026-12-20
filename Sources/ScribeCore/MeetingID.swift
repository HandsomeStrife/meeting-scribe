import Foundation

/// Turn arbitrary text into a URL/file-safe slug: lowercase ASCII words joined by single hyphens.
public func slugify(_ s: String, maxLength: Int = 60) -> String {
    let folded = s.folding(options: [.diacriticInsensitive, .widthInsensitive],
                           locale: Locale(identifier: "en_US")).lowercased()
    var out = ""
    var pendingHyphen = false
    for ch in folded {
        if ch.isASCII, ch.isLetter || ch.isNumber {
            if pendingHyphen, !out.isEmpty { out.append("-") }
            pendingHyphen = false
            out.append(ch)
        } else {
            pendingHyphen = true
        }
    }
    if out.count > maxLength {
        out = String(out.prefix(maxLength))
    }
    while out.hasSuffix("-") { out.removeLast() }
    return out
}

/// A sortable meeting id: "yyyyMMdd-HHmmss" in the given time zone, with "-<slug>" appended
/// when a usable title is supplied.
public func makeMeetingID(title: String?, start: Date, calendar: Calendar, timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = calendar
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let stamp = formatter.string(from: start)

    if let title {
        let slug = slugify(title)
        if !slug.isEmpty {
            return "\(stamp)-\(slug)"
        }
    }
    return stamp
}
