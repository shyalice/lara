import SwiftUI
import Foundation

struct carcolorentry {
    let name: String
    let coloroff: Int

    let ogb: UInt8
    let ogg: UInt8
    let ogr: UInt8
    let oga: UInt8

    var b: UInt8
    var g: UInt8
    var r: UInt8
    var a: UInt8
}

enum carparser {
    static func tou32be(_ data: Data, _ off: Int) -> UInt32 {
        (UInt32(data[off]) << 24) |
        (UInt32(data[off + 1]) << 16) |
        (UInt32(data[off + 2]) << 8) |
        UInt32(data[off + 3])
    }

    static func tou16be(_ data: Data, _ off: Int) -> UInt16 {
        (UInt16(data[off]) << 8) |
        UInt16(data[off + 1])
    }

    static func parse(_ data: Data) throws -> [carcolorentry] {
        let magic = String(bytes: data[0..<8], encoding: .ascii)
        guard magic == "BOMStore" else {
            throw NSError(domain: "CAR", code: 1, userInfo: [NSLocalizedDescriptionKey: "invalid file"])
        }

        let idxoff = Int(tou32be(data, 0x10))
        let varoff = Int(tou32be(data, 0x18))

        let varcount = Int(tou32be(data, varoff))
        var p = varoff + 4

        var blocks: [String: Int] = [:]

        for _ in 0..<varcount {
            let id = Int(tou32be(data, p)); p += 4
            let len = Int(data[p]); p += 1

            let name = String(bytes: data[p..<p+len], encoding: .ascii) ?? ""
            p += len

            blocks[name] = id
        }

        guard let colorsblock = blocks["COLORS"] else {
            throw NSError(domain: "CAR", code: 2)
        }

        let nptr = Int(tou32be(data, idxoff))
        var ptrs: [(Int, Int)] = []

        for i in 0..<nptr {
            let off = Int(tou32be(data, idxoff + 4 + i*8))
            let len = Int(tou32be(data, idxoff + 4 + i*8 + 4))
            ptrs.append((off, len))
        }

        let root = ptrs[colorsblock]

        let treemagic = String(bytes: data[root.0..<root.0+4], encoding: .ascii)
        guard treemagic == "tree" else { throw NSError(domain: "CAR", code: 3) }

        let childid = Int(tou32be(data, root.0 + 8))
        let child = ptrs[childid]

        let isleaf = tou16be(data, child.0)
        let count = Int(tou16be(data, child.0 + 2))

        guard isleaf != 0 else { throw NSError(domain: "CAR", code: 4) }

        var result: [carcolorentry] = []

        for i in 0..<count {
            let eOff = child.0 + 12 + i*8

            let valblk = Int(tou32be(data, eOff))
            let keyblk = Int(tou32be(data, eOff + 4))

            let key = ptrs[keyblk]
            let val = ptrs[valblk]

            var s = key.0
            let end = key.0 + key.1

            while s < end && data[s] == 0 { s += 1 }

            var e = s
            while e < end && data[e] != 0 { e += 1 }

            let name = String(bytes: data[s..<e], encoding: .ascii) ?? "?"

            let cOff = val.0 + 8

            let b = data[cOff]
            let g = data[cOff+1]
            let r = data[cOff+2]
            let a = data[cOff+3]

            result.append(carcolorentry(
                name: name,
                coloroff: cOff,
                ogb: b, ogg: g, ogr: r, oga: a,
                b: b, g: g, r: r, a: a
            ))
        }

        return result.sorted { $0.name < $1.name }
    }
}

struct entry: Identifiable {
    let id = UUID()
    let name: String

    let ogr: UInt8
    let ogg: UInt8
    let ogb: UInt8
    let oga: UInt8

    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    var edited: Bool {
        r != ogr || g != ogg || b != ogb || a != oga
    }

    var color: Color {
        Color(
            red: Double(r)/255,
            green: Double(g)/255,
            blue: Double(b)/255,
            opacity: Double(a)/255
        )
    }

    var hex: String {
        "#" + String(format: "%02X%02X%02X (%02X)", r, g, b, a)
    }
}

struct SystemColor: View {
    @ObservedObject var mgr: laramgr
    @State private var entries: [entry] = []
    @State private var status = "Not loaded"
    @State private var parsedentries: [carcolorentry] = []
    @State private var originalDataByPath: [String: Data] = [:]
    @State private var filter = ""

    private let colorRoots = [
        "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle",
        "/System/Library/PrivateFrameworks/CoreUI.framework",
        "/System/Library/PrivateFrameworks/SpringBoard.framework",
        "/System/Library/PrivateFrameworks/SpringBoardHome.framework",
        "/System/Library/PrivateFrameworks/SpringBoardUIServices.framework",
        "/System/Library/PrivateFrameworks/CoverSheet.framework",
        "/System/Library/PrivateFrameworks/ControlCenterUI.framework",
        "/System/Library/Frameworks/UIKitCore.framework"
    ]

    private func candidateColorPaths() -> [String] {
        let fm = FileManager.default
        var paths = [
            "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/iOSRepositories/DarkStandard.car",
            "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/iOSRepositories/LightStandard.car",
            "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/iOSRepositories/Default.car",
            "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/Assets.car",
            "/System/Library/PrivateFrameworks/CoreUI.framework/Assets.car"
        ]
        for root in colorRoots where fm.fileExists(atPath: root) {
            if let enumerator = fm.enumerator(atPath: root) {
                for case let relative as String in enumerator {
                    guard relative.lowercased().hasSuffix(".car") else { continue }
                    paths.append((root as NSString).appendingPathComponent(relative))
                }
            }
        }
        return Array(NSOrderedSet(array: paths)) as? [String] ?? paths
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Search color or battery", text: $filter)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    ForEach(entries.indices.filter { index in
                        filter.isEmpty || entries[index].name.localizedCaseInsensitiveContains(filter)
                    }, id: \.self) { i in
                        let e = entries[i]
                        
                        HStack {
                            ColorPicker("", selection: Binding(
                                get: { e.color },
                                set: { newColor in
                                    let ui = UIColor(newColor)
                                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                                    
                                    entries[i].r = clamptouint8(r)
                                    entries[i].g = clamptouint8(g)
                                    entries[i].b = clamptouint8(b)
                                    entries[i].a = clamptouint8(a)
                                }
                            ))
                            .labelsHidden()
                            .frame(width: 40)
                            
                            VStack(alignment: .leading) {
                                Text(e.name)
                                    .font(.caption)
                                    .bold()
                                
                                Text(e.hex)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                        }
                    }
                } footer: {
                    Text("[Respring](https://roooot.dev/respring.html) to apply. \n")
                    + Text(status)
                }
                
                Section {
                    HStack(alignment: .top) {
                        AsyncImage(url: URL(string: "https://github.com/yupa-tt.png")) { image in
                            image
                                .resizable()
                                .scaledToFill()
                        } placeholder: {
                            ProgressView()
                        }
                        .frame(width: 40, height: 40)
                        .clipShape(Circle())
                        
                        VStack(alignment: .leading) {
                            Text("Yupa")
                                .font(.headline)
                            
                            Text("The original [SystemColors Patcher](https://yupa-tt.github.io/SystemColor/).")
                                .font(.subheadline)
                                .foregroundColor(Color.secondary)
                        }
                        
                        Spacer()
                    }
                    .onTapGesture {
                        if let url = URL(string: "https://github.com/yupa-tt"),
                           UIApplication.shared.canOpenURL(url) {
                            UIApplication.shared.open(url)
                        }
                    }
                } header: {
                    Text("Credits")
                }
            }
            .navigationTitle("SystemColors")
            .toolbar {
                Button {
                    apply()
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                }
            }
            .onAppear(perform: load)
        }
    }

    func load() {
        var valid: [(String, Data, [carcolorentry])] = []
        for path in candidateColorPaths() {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: path))
                let parsed = try carparser.parse(data)
                guard !parsed.isEmpty else { continue }
                valid.append((path, data, parsed))
            } catch {
                continue
            }
        }

        guard !valid.isEmpty else {
            status = "Failed: no compatible CoreUI color catalog found"
            return
        }

        originalDataByPath = Dictionary(uniqueKeysWithValues: valid.map { ($0.0, $0.1) })
        // Battery/status-bar colors can live outside the main CoreUI catalog.
        var merged: [String: carcolorentry] = [:]
        for (_, _, colors) in valid {
            for color in colors where merged[color.name] == nil {
                merged[color.name] = color
            }
        }
        let allColors = merged.values.sorted { $0.name < $1.name }
        parsedentries = allColors
        entries = allColors.map {
            entry(name: $0.name, ogr: $0.ogr, ogg: $0.ogg, ogb: $0.ogb, oga: $0.oga,
                  r: $0.ogr, g: $0.ogg, b: $0.ogb, a: $0.oga)
        }
        status = "Loaded \(entries.count) colors from \(valid.count) catalog(s)"
    }

    func apply() {
        guard !originalDataByPath.isEmpty else {
            status = "No original data"
            return
        }

        var patched = 0
        var errors: [String] = []
        for (path, data) in originalDataByPath {
            do {
                var output = data
                let catalogEntries = try carparser.parse(data)
                let edited = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })
                for color in catalogEntries {
                    guard let value = edited[color.name] else { continue }
                    output[color.coloroff] = value.b
                    output[color.coloroff + 1] = value.g
                    output[color.coloroff + 2] = value.r
                    output[color.coloroff + 3] = value.a
                }

                let tmp = NSTemporaryDirectory() + "patched_\(UUID().uuidString).car"
                try output.write(to: URL(fileURLWithPath: tmp))
                let result = mgr.lara_overwritefile(target: path, source: tmp)
                try? FileManager.default.removeItem(atPath: tmp)
                if result.ok { patched += 1 } else { errors.append(result.message) }
            } catch {
                errors.append("\((path as NSString).lastPathComponent): \(error.localizedDescription)")
            }
        }
        status = errors.isEmpty
            ? "Patched \(patched) color catalog(s)"
            : "Patched \(patched), failed \(errors.count): \(errors.first ?? "unknown")"
    }
    
    func clamptouint8(_ value: CGFloat) -> UInt8 {
        UInt8(max(0, min(255, Int(value * 255))))
    }
}
