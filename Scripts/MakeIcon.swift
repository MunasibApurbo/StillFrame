// Run together with StillFrameLogo.swift, as in build.sh.
let icon = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: icon, withIntermediateDirectories: true)

func png(_ side: Int, mask: Bool) throws -> Data {
    let rep = NSBitmapImageRep(cgImage: StillFrameLogo.image(side: side, mask: mask))
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return data
}

if icon.pathExtension == "iconset" {
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let suffix = scale == 1 ? "" : "@2x"
            let file = "icon_\(size)x\(size)\(suffix).png"
            try png(size * scale, mask: false).write(to: icon.appendingPathComponent(file))
        }
    }
    exit(0)
}

let assets = icon.appendingPathComponent("Assets")
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
try png(1024, mask: true).write(to: assets.appendingPathComponent("Viewfinder.png"))

func color(_ value: NSColor) -> String {
    "srgb:\(value.redComponent),\(value.greenComponent),\(value.blueComponent),1"
}
let olive = color(StillFrameLogo.olive)
let citron = color(StillFrameLogo.citron)
let recipe = """
{
  "fill-specializations": [
    {"value": {"solid": "\(citron)"}},
    {"appearance": "dark", "value": {"solid": "\(olive)"}}
  ],
  "groups": [{
    "layers": [{
      "name": "Viewfinder", "image-name": "Viewfinder.png", "glass": false,
      "fill-specializations": [
        {"value": {"solid": "\(olive)"}},
        {"appearance": "dark", "value": {"solid": "\(citron)"}}
      ]
    }],
    "shadow": {"kind": "neutral", "opacity": 0},
    "specular": false,
    "translucency": {"enabled": false, "value": 0.5}
  }],
  "supported-platforms": {"squares": ["macOS"]}
}
"""
try Data(recipe.utf8).write(to: icon.appendingPathComponent("icon.json"))
