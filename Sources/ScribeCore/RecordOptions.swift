import Foundation

/// Parsed command-line options for the scribe-record tool.
public struct RecordOptions: Equatable, Sendable {
    public let appBundleID: String
    public let title: String?
    public let modelPath: URL?
    public let outDirectory: URL?
    public let seconds: Int?

    public init(appBundleID: String, title: String?, modelPath: URL?, outDirectory: URL?, seconds: Int?) {
        self.appBundleID = appBundleID
        self.title = title
        self.modelPath = modelPath
        self.outDirectory = outDirectory
        self.seconds = seconds
    }
}

public enum RecordArgumentError: Error, Equatable {
    case missingApp
    case missingValue(String)
    case unknownFlag(String)
    case invalidSeconds(String)
}

/// Parse `--app <id> [--title <t>] [--model <path>] [--out <dir>] [--seconds <n>]`.
public func parseRecordArguments(_ args: [String]) throws -> RecordOptions {
    var appBundleID: String?
    var title: String?
    var modelPath: URL?
    var outDirectory: URL?
    var seconds: Int?

    var index = 0
    while index < args.count {
        let flag = args[index]
        func value() throws -> String {
            guard index + 1 < args.count else { throw RecordArgumentError.missingValue(flag) }
            index += 1
            return args[index]
        }
        switch flag {
        case "--app": appBundleID = try value()
        case "--title": title = try value()
        case "--model": modelPath = URL(fileURLWithPath: try value())
        case "--out": outDirectory = URL(fileURLWithPath: try value())
        case "--seconds":
            let raw = try value()
            guard let n = Int(raw) else { throw RecordArgumentError.invalidSeconds(raw) }
            seconds = n
        default:
            throw RecordArgumentError.unknownFlag(flag)
        }
        index += 1
    }

    guard let appBundleID else { throw RecordArgumentError.missingApp }
    return RecordOptions(appBundleID: appBundleID, title: title, modelPath: modelPath,
                         outDirectory: outDirectory, seconds: seconds)
}
