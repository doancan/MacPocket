import Foundation

/// Cumulative bytes one process has moved over its sockets, as `nettop` reports them.
public struct NetworkTrafficSample: Equatable, Sendable {
    public let pid: Int32
    /// `nettop` truncates names to ~15 characters; the app replaces it with the full name when it can.
    public let name: String
    public let bytesIn: UInt64
    public let bytesOut: UInt64
    /// Tells a reused PID apart from the process seen before; nil when it could not be read.
    public let stamp: ProcessStamp?

    public init(pid: Int32, name: String, bytesIn: UInt64, bytesOut: UInt64, stamp: ProcessStamp? = nil) {
        self.pid = pid
        self.name = name
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.stamp = stamp
    }
}

/// One process in the traffic list: current rate and what it moved since the list started watching.
public struct NetworkTrafficRow: Identifiable, Equatable, Sendable {
    public let pid: Int32
    public let name: String
    /// Bytes per second over the last interval.
    public let downloadRate: Double
    public let uploadRate: Double
    /// Bytes since the process was first seen in this session.
    public let sessionDownload: UInt64
    public let sessionUpload: UInt64
    public var id: Int32 { pid }

    public var totalRate: Double { downloadRate + uploadRate }
    public var sessionTotal: UInt64 { sessionDownload &+ sessionUpload }
    public var isActive: Bool { totalRate > 0 }
}

/// Processes that belong together (an app and its helpers) summed into one line.
public struct NetworkTrafficGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let rows: [NetworkTrafficRow]

    // Rows are immutable: calculate their sums once, rather than on every sort comparison and UI read.
    public let downloadRate: Double
    public let uploadRate: Double
    public let sessionDownload: UInt64
    public let sessionUpload: UInt64
    public var totalRate: Double { downloadRate + uploadRate }

    init(id: String, name: String, rows: [NetworkTrafficRow]) {
        self.id = id
        self.name = name
        self.rows = rows
        var download = 0.0, upload = 0.0
        var received: UInt64 = 0, sent: UInt64 = 0
        for row in rows {
            download += row.downloadRate
            upload += row.uploadRate
            received = received &+ row.sessionDownload
            sent = sent &+ row.sessionUpload
        }
        downloadRate = download
        uploadRate = upload
        sessionDownload = received
        sessionUpload = sent
    }
    public var sessionTotal: UInt64 { sessionDownload &+ sessionUpload }
    public var isActive: Bool { totalRate > 0 }
}

public enum NetworkTraffic {
    /// Sums rows sharing an owner (e.g. the `.app` bundle a helper lives in). Rows without one stay alone.
    public static func group(_ rows: [NetworkTrafficRow],
                             owner: (NetworkTrafficRow) -> (id: String, name: String)?) -> [NetworkTrafficGroup] {
        var order: [String] = []
        var names: [String: String] = [:]
        var members: [String: [NetworkTrafficRow]] = [:]
        for row in rows {
            let key: String, name: String
            if let found = owner(row) { key = found.id; name = found.name } else { key = "pid:\(row.pid)"; name = row.name }
            if members[key] == nil { order.append(key); names[key] = name }
            members[key, default: []].append(row)
        }
        return order.map { NetworkTrafficGroup(id: $0, name: names[$0] ?? $0, rows: members[$0] ?? []) }
            .sorted {
                $0.totalRate != $1.totalRate ? $0.totalRate > $1.totalRate
                    : $0.sessionTotal != $1.sessionTotal ? $0.sessionTotal > $1.sessionTotal : $0.name < $1.name
            }
    }

    /// One sample, per process, raw byte counts, no header resolution. `-t external` leaves out loopback: traffic
    /// between programs on this Mac (a language server, a dev server) is not network traffic, and counted on
    /// loopback it shows up twice, as upload and download.
    public static let nettopArguments = ["-P", "-L", "1", "-n", "-x", "-t", "external", "-J", "bytes_in,bytes_out"]
    public static let nettopPath = "/usr/bin/nettop"

    /// Parses `nettop -P -L 1 -x -J bytes_in,bytes_out` CSV: a header line, then `name.pid,in,out,`.
    /// Names may contain dots and commas, so fields are taken from the right.
    public static func parse(_ output: String) -> [NetworkTrafficSample] {
        var samples: [NetworkTrafficSample] = []
        for line in output.split(whereSeparator: \.isNewline) {
            var fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if fields.last?.isEmpty == true { fields.removeLast() }
            guard fields.count >= 3,
                  let bytesOut = UInt64(fields[fields.count - 1].trimmingCharacters(in: .whitespaces)),
                  let bytesIn = UInt64(fields[fields.count - 2].trimmingCharacters(in: .whitespaces)) else { continue }
            let label = fields[0..<(fields.count - 2)].joined(separator: ",")
            guard let dot = label.lastIndex(of: "."), let pid = Int32(label[label.index(after: dot)...]), pid > 0 else { continue }
            let name = String(label[..<dot])
            samples.append(NetworkTrafficSample(pid: pid, name: name.isEmpty ? String(localized: "PID \(String(pid))") : name, bytesIn: bytesIn, bytesOut: bytesOut))
        }
        return samples
    }
}

/// Turns successive cumulative samples into rates and session totals.
public struct NetworkTrafficTracker: Sendable {
    private struct Entry: Sendable {
        var name: String
        var stamp: ProcessStamp?
        var lastIn: UInt64
        var lastOut: UInt64
        /// What the process moved while watched. Kept separately from the counters because `nettop` counts only
        /// open connections: a closed one lowers the counter while the process lives on.
        var sessionIn: UInt64 = 0
        var sessionOut: UInt64 = 0
    }

    private var entries: [Int32: Entry] = [:]
    private var lastTime: Date?

    /// Traffic of processes that have since exited (or whose PID was reused). It stays in the session total, so
    /// the total never goes down when a process ends.
    public private(set) var retiredDownload: UInt64 = 0
    public private(set) var retiredUpload: UInt64 = 0

    public init() {}

    /// A process seen for the first time starts at zero: its earlier traffic happened before we were watching. A
    /// reused PID (another start time) starts over the same way. A counter that goes down for the same process
    /// means a connection closed: that interval adds nothing and counting continues from the new value.
    public mutating func update(_ samples: [NetworkTrafficSample], at time: Date) -> [NetworkTrafficRow] {
        let interval = lastTime.map { time.timeIntervalSince($0) } ?? 0
        lastTime = time
        var next: [Int32: Entry] = [:]
        var rows: [NetworkTrafficRow] = []
        for sample in samples {
            var downloadRate = 0.0, uploadRate = 0.0
            var entry: Entry
            if var known = entries[sample.pid], Self.isSameProcess(known, sample) {
                let received = sample.bytesIn > known.lastIn ? sample.bytesIn - known.lastIn : 0
                let sent = sample.bytesOut > known.lastOut ? sample.bytesOut - known.lastOut : 0
                if interval > 0 {
                    downloadRate = Double(received) / interval
                    uploadRate = Double(sent) / interval
                }
                known.sessionIn &+= received
                known.sessionOut &+= sent
                known.lastIn = sample.bytesIn
                known.lastOut = sample.bytesOut
                known.name = sample.name
                known.stamp = sample.stamp ?? known.stamp
                entry = known
            } else {
                if let reused = entries[sample.pid] { retire(reused) }
                entry = Entry(name: sample.name, stamp: sample.stamp, lastIn: sample.bytesIn, lastOut: sample.bytesOut)
            }
            next[sample.pid] = entry
            rows.append(NetworkTrafficRow(pid: sample.pid, name: entry.name, downloadRate: downloadRate, uploadRate: uploadRate,
                                          sessionDownload: entry.sessionIn, sessionUpload: entry.sessionOut))
        }
        for (pid, gone) in entries where next[pid] == nil { retire(gone) }
        entries = next
        return rows.sorted {
            $0.totalRate != $1.totalRate ? $0.totalRate > $1.totalRate
                : $0.sessionTotal != $1.sessionTotal ? $0.sessionTotal > $1.sessionTotal : $0.pid < $1.pid
        }
    }

    /// The start time decides when both readings have one. Without it, a counter going down is the only hint of
    /// a reused PID.
    private static func isSameProcess(_ known: Entry, _ sample: NetworkTrafficSample) -> Bool {
        if let before = known.stamp, let now = sample.stamp { return before == now }
        return sample.bytesIn >= known.lastIn && sample.bytesOut >= known.lastOut
    }

    private mutating func retire(_ entry: Entry) {
        retiredDownload &+= entry.sessionIn
        retiredUpload &+= entry.sessionOut
    }

    public mutating func reset() {
        entries = [:]
        retiredDownload = 0
        retiredUpload = 0
        lastTime = nil
    }
}
