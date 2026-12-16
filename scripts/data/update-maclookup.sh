#!/bin/bash
# Bundle the MACLookup snapshot for offline manufacturer lookup, converted from its JSON download to the same
# "PREFIX<TAB>Vendor" lines as the IEEE table: the app then never decodes the 9 MB JSON document.
set -euo pipefail
macpocket_root="$(cd "$(dirname "$0")/../.." && pwd)"
macpocket_work="$(mktemp -d)"
trap 'rm -rf "$macpocket_work"' EXIT
curl -fsSL --retry 2 --max-time 120 \
    https://maclookup.app/downloads/json-database/get-db -o "$macpocket_work/maclookup.json"
cat > "$macpocket_work/convert.swift" <<'SWIFT'
import Foundation
// Hardware prefixes only: private placeholders and CID assignments cannot identify hardware.
struct Entry: Decodable {
    let macPrefix: String
    let vendorName: String
    let `private`: Bool
    let blockType: String
}
let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
guard entries.count >= 50_000 else { fatalError("Unexpected MACLookup database payload: \(entries.count) records") }
let lengths = ["MA-L": 6, "MA-M": 7, "MA-S": 9, "IAB": 9]
var table: [String: String] = [:]
for entry in entries where !entry.private {
    let hex = entry.macPrefix.replacingOccurrences(of: ":", with: "").uppercased()
    let name = entry.vendorName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard hex.count == lengths[entry.blockType], hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }),
          !name.isEmpty else { continue }
    guard !name.contains(where: { $0 == "\t" || $0.isNewline }) else { fatalError("Separator inside the vendor name of \(hex)") }
    table[hex] = name
}
let text = table.keys.sorted().map { "\($0)\t\(table[$0] ?? "")\n" }.joined()
try ((Data(text.utf8) as NSData).compressed(using: .lzfse) as Data).write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
print("MACLookup: \(entries.count) records, \(table.count) prefixes")
SWIFT
swift "$macpocket_work/convert.swift" "$macpocket_work/maclookup.json" "$macpocket_root/Resources/maclookup.tsv.lzfse"
ls -lh "$macpocket_root/Resources/maclookup.tsv.lzfse"
