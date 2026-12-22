import Foundation

/// Parsed command-line options for the scribe-record tool.
public struct RecordOptions: Equatable, Sendable {
    public let appBundleID: String
    public let title: String?
    public let modelPath: URL?
    public let outDirectory: URL?
    public let seconds: Int?
    public let diarize: Bool
    public let useCalendar: Bool
    public let deliver: Bool
    public let deliverLocalPath: String?
    public let destinationHost: String
    public let destinationPath: String
    public let sshConfigPath: String?
    public let identityFile: String?

    public init(appBundleID: String, title: String?, modelPath: URL?, outDirectory: URL?,
                seconds: Int?, diarize: Bool = true, useCalendar: Bool = true, deliver: Bool = false,
                deliverLocalPath: String? = nil,
                destinationHost: String = "cerberus",
                destinationPath: String = "/srv/apps/transcripts/storage/incoming",
                sshConfigPath: String? = nil, identityFile: String? = nil) {
        self.appBundleID = appBundleID
        self.title = title
        self.modelPath = modelPath
        self.outDirectory = outDirectory
        self.seconds = seconds
        self.diarize = diarize
        self.useCalendar = useCalendar
        self.deliver = deliver
        self.deliverLocalPath = deliverLocalPath
        self.destinationHost = destinationHost
        self.destinationPath = destinationPath
        self.sshConfigPath = sshConfigPath
        self.identityFile = identityFile
    }
}

public enum RecordArgumentError: Error, Equatable {
    case missingApp
    case missingValue(String)
    case unknownFlag(String)
    case invalidSeconds(String)
    case conflictingDelivery
}

/// Parse the scribe-record arguments:
/// `--app <id> [--title <t>] [--model <path>] [--out <dir>] [--seconds <n>]`
/// `[--no-diarize] [--no-calendar] [--deliver] [--deliver-local <dir>] [--dest-host <h>]`
/// `[--dest-path <p>] [--ssh-config <path>] [--identity <path>]`.
/// `--deliver` (SSH) and `--deliver-local` are mutually exclusive.
public func parseRecordArguments(_ args: [String]) throws -> RecordOptions {
    var appBundleID: String?
    var title: String?
    var modelPath: URL?
    var outDirectory: URL?
    var seconds: Int?
    var diarize = true
    var useCalendar = true
    var deliver = false
    var deliverLocalPath: String?
    var destinationHost = "cerberus"
    var destinationPath = "/srv/apps/transcripts/storage/incoming"
    var sshConfigPath: String?
    var identityFile: String?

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
        case "--no-diarize": diarize = false
        case "--no-calendar": useCalendar = false
        case "--deliver": deliver = true
        case "--deliver-local": deliverLocalPath = try value()
        case "--dest-host": destinationHost = try value()
        case "--dest-path": destinationPath = try value()
        case "--ssh-config": sshConfigPath = try value()
        case "--identity": identityFile = try value()
        default:
            throw RecordArgumentError.unknownFlag(flag)
        }
        index += 1
    }

    guard let appBundleID else { throw RecordArgumentError.missingApp }
    if deliver && deliverLocalPath != nil { throw RecordArgumentError.conflictingDelivery }
    return RecordOptions(appBundleID: appBundleID, title: title, modelPath: modelPath,
                         outDirectory: outDirectory, seconds: seconds, diarize: diarize,
                         useCalendar: useCalendar, deliver: deliver, deliverLocalPath: deliverLocalPath,
                         destinationHost: destinationHost,
                         destinationPath: destinationPath, sshConfigPath: sshConfigPath,
                         identityFile: identityFile)
}
