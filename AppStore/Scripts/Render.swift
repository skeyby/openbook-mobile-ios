import AppKit

// Reproduce the approved artwork from unframed simulator captures.
guard CommandLine.arguments.count == 3 else {
  throw RenderError.invalidArguments
}
enum RenderError: Error {
  case invalidArguments
  case invalidCapture(String)
  case encodingFailed(String)
}
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
for pad in [false, true] {
  let w: CGFloat = pad ? 2064 : 1320
  let h: CGFloat = pad ? 2752 : 2868
  func color(_ n: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
      srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
      blue: CGFloat(n & 255) / 255, alpha: alpha)
  }
  func rect(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGRect {
    CGRect(x: x, y: h - y - b, width: a, height: b)
  }
  func txt(_ value: String, _ top: CGFloat, _ size: CGFloat, _ c: Int) {
    var sz = size
    while true {
      let font = NSFont.systemFont(ofSize: sz, weight: .bold)
      let t = NSAttributedString(
        string: value, attributes: [.font: font, .foregroundColor: color(c), .kern: sz * -0.036])
      let width = t.size().width
      if width > w * 0.864 {
        sz -= 1
        continue
      }
      t.draw(at: CGPoint(x: (w - width) / 2, y: h - top - font.ascender))
      break
    }
  }
  func pic(_ image: NSImage, _ r: CGRect, _ radius: CGFloat, _ shadow: Bool) {
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    let shape = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    if shadow {
      ctx.saveGState()
      ctx.setShadow(
        offset: CGSize(width: 0, height: -20), blur: 55, color: color(0x171437, 0.22).cgColor)
      color(0x151527).setFill()
      shape.fill()
      ctx.restoreGState()
    }
    shape.addClip()
    image.draw(
      in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false,
      hints: [.interpolation: NSImageInterpolation.high.rawValue])
    ctx.restoreGState()
  }
  let names = ["feed", "thread", "compose", "profile", "chat", "saved"]
  let titles = [
    "it": [
      ["Il tuo", "Fediverso."], ["Entra nella", "conversazione."], ["Condividi", "a modo tuo."],
      ["Scopri nuove", "prospettive."], ["Continua", "in privato."], ["Conserva", "ciò che ami."],
    ],
    "en": [
      ["Your", "Fediverse."], ["Join the", "conversation."], ["Share it", "your way."],
      ["Discover new", "perspectives."], ["Keep chatting", "in private."],
      ["Save what", "you love."],
    ],
    "fi": [
      ["Sinun", "fediversumisi."], ["Tule mukaan", "keskusteluun."], ["Jaa omalla", "tavallasi."],
      ["Löydä uusia", "näkökulmia."], ["Jatka juttua", "yksityisesti."],
      ["Tallenna", "suosikkisi."],
    ],
  ]

  let device = pad ? "iPad" : "Medium"
  let kind = pad ? "iPad" : "iPhone"
  let mw: CGFloat = pad ? w : 1206
  let mh: CGFloat = pad ? h : 2622
  for (lang, headlines) in titles {
    let directory = output.appendingPathComponent(kind).appendingPathComponent(lang)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for i in names.indices where !pad || names[i] == "compose" {
      try autoreleasepool {
        let path = input.appendingPathComponent(kind).appendingPathComponent(lang)
          .appendingPathComponent(names[i] + ".png")
        guard let img = NSImage(contentsOf: path), let rep = img.representations.first,
          rep.pixelsWide == Int(w), rep.pixelsHigh == Int(h)
        else { throw RenderError.invalidCapture(path.path) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let ctx = CGContext(
          data: nil, width: Int(mw), height: Int(mh), bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.scaleBy(x: mw / w, y: mh / h)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGradient(colors: [0xfcfbff, 0xe6e3ff, 0xbfbaff].map { color($0) })!.draw(
          in: rect(0, 0, w, h), angle: -81)
        for j in 0..<4 {
          let arc = NSBezierPath(
            ovalIn: rect(
              -840 + CGFloat(i % 3) * 130, 720 + CGFloat(j) * 160, pad ? 4100 : 3200, 2900))
          color(0xffffff, 0.13).setFill()
          arc.fill()
        }
        let t = headlines[i]
        txt(t[0], pad ? 85 : 129, pad ? 165 : 147, 0x17162d)
        txt(t[1], pad ? 262 : 297, pad ? 172 : 154, 0x5848ed)
        if pad {
          // Isolate the centered composer sheet from the dimmed timeline at 1.5x.
          let width: CGFloat = 1734
          let frame = rect((w - width) / 2, 600, width, width * 1316 / 1156)
          let mask = NSBezierPath(roundedRect: frame, xRadius: 100, yRadius: 100)
          ctx.saveGState()
          ctx.setShadow(
            offset: CGSize(width: 0, height: -20), blur: 55, color: color(0x171437, 0.22).cgColor)
          color(0x171437).setFill()
          mask.fill()
          ctx.restoreGState()
          mask.addClip()
          let tw: CGFloat = 3096
          pic(img, rect((w - tw) / 2, 600 - 718 * 1.5, tw, tw * 4 / 3), 0, false)
        } else {
          let width: CGFloat = i == 4 ? 1016 : 1172
          pic(
            img, rect((w - width) / 2, 548, width, width * img.size.height / img.size.width), 108,
            true)
        }
        let file = directory.appendingPathComponent(
          "0" + String(i + 1) + "-" + names[i] + "-" + lang + "-" + device + ".png")
        guard let pixels = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:])
        else { throw RenderError.encodingFailed(file.path) }
        try png.write(to: file, options: .atomic)
      }
    }
  }
}
