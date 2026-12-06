import Foundation

func words(_ values: UInt32...) -> Data {
    var data = Data()
    for value in values {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }
    return data
}

func record(_ item: String, _ key: String, type: String, value: Data) -> Data {
    var entry = words(UInt32(item.utf16.count))
    for unit in item.utf16 {
        entry.append(UInt8(unit >> 8))
        entry.append(UInt8(truncatingIfNeeded: unit))
    }
    entry.append(contentsOf: key.utf8)
    entry.append(contentsOf: type.utf8)
    if type == "blob" { entry.append(words(UInt32(value.count))) }
    entry.append(value)
    return entry
}

func binaryPlist(_ values: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
}

func icon(_ name: String, x: UInt32, y: UInt32) -> Data {
    record(name, "Iloc", type: "blob", value: words(x, y, 0xFFFFFFFF, 0xFFFF0000))
}

/// Finder stores these few records in a one-page B-tree inside a buddy allocator.
/// Layout format reference: https://github.com/go-macos/dsstore
func finderStore(records: [Data]) throws -> Data {
    let allocatorOffset = 2048
    let directoryOffset = 64
    let leafOffset = 4096
    let pageSize = 4096

    var leaf = words(0, UInt32(records.count))
    for entry in records { leaf.append(entry) }
    guard leaf.count <= pageSize else { throw CocoaError(.fileWriteOutOfSpace) }

    var allocator = words(3, 0, UInt32(allocatorOffset) | 11, UInt32(directoryOffset) | 5, UInt32(leafOffset) | 12)
    allocator.append(Data(count: 253 * 4))
    allocator.append(words(1))
    allocator.append(4)
    allocator.append(contentsOf: "DSDB".utf8)
    allocator.append(words(1))
    for power in 0..<32 {
        switch power {
        case 5:
            allocator.append(words(1, 96))
        case 7...10, 13...30:
            allocator.append(words(1, 1 << power))
        default:
            allocator.append(words(0))
        }
    }

    var store = Data(count: 4 + leafOffset + pageSize)
    let header = words(1) + Data("Bud1".utf8) + words(2048, 2048, 2048)
    store.replaceSubrange(0..<header.count, with: header)
    // File offsets in the allocator omit the four bytes before the magic.
    let directory = words(2, 0, UInt32(records.count), 1, UInt32(pageSize))
    store.replaceSubrange((directoryOffset + 4)..<(directoryOffset + 4 + directory.count), with: directory)
    store.replaceSubrange((allocatorOffset + 4)..<(allocatorOffset + 4 + allocator.count), with: allocator)
    store.replaceSubrange((leafOffset + 4)..<(leafOffset + 4 + leaf.count), with: leaf)
    return store
}

let volume = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let backgroundAlias = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
let window = try binaryPlist([
    "WindowBounds": "{{160, 144}, {704, 384}}",
    "ContainerShowSidebar": false,
    "SidebarWidth": 0,
    "ShowSidebar": false,
    "ShowStatusBar": false,
    "ShowTabView": false,
    "ShowToolbar": false,
    "ShowPathbar": false,
])
let view = try binaryPlist([
    "arrangeBy": "none",
    "backgroundColorBlue": 1.0,
    "backgroundColorGreen": 1.0,
    "backgroundColorRed": 1.0,
    "backgroundImageAlias": backgroundAlias,
    "backgroundType": 2,
    "gridOffsetX": 0.0,
    "gridOffsetY": 0.0,
    "gridSpacing": 64.0,
    "iconSize": 100.0,
    "labelOnBottom": true,
    "scrollPositionX": 0.0,
    "scrollPositionY": 0.0,
    "showIconPreview": true,
    "showItemInfo": false,
    "textSize": 14.0,
    "viewOptionsVersion": 1,
])
// Records are sorted by Finder's case-insensitive filename, then by record key.
let store = try finderStore(records: [
    record(".", "bwsp", type: "blob", value: window),
    record(".", "icvl", type: "type", value: Data("icnv".utf8)),
    record(".", "icvp", type: "blob", value: view),
    record(".", "vSrn", type: "long", value: words(1)),
    icon("Applications", x: 512, y: 229),
    icon("Mindrr.app", x: 192, y: 229),
])
try store.write(to: volume.appendingPathComponent(".DS_Store"), options: .atomic)
