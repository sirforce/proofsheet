// Renders the Proofsheet 1.3 launch video (SCRIPT.md) from the real screenshots in docs/images.
// Every frame of the app is a screenshot; this program only crops, moves and cuts them, and
// draws the script's on-screen text, highlights and captions. No dependencies beyond the SDK.
//
//   swiftc -O marketing/launch-video/render.swift -o build/render-launch-video
//   build/render-launch-video <repo root> <output dir> [--no-captions] [--stills <t> <t> …]
//
// Writes the 50-second and 15-second cuts in 16:9 (1920×1080) and 9:16 (1080×1920), an SRT
// caption file per cut, and VOICEOVER.md (the narration with the time each line starts).

import AppKit
import AVFoundation
import ImageIO

// MARK: - Look (SCRIPT.md, "Notes for whichever video tool you use")

func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
}
let background = hex(0x0b0d10)
let ink = hex(0xe6edf3)
let muted = hex(0x8b949e)
let accent = hex(0x6fa9e8)
let coral = hex(0xf0886c)
let amber = hex(0xd29922)
let fps = 30

func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
func ease(_ x: Double) -> Double { let t = clamp01(x); return t * t * (3 - 2 * t) }
func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }
func fade(_ t: Double, _ start: Double, _ end: Double, _ ramp: Double = 0.15) -> CGFloat {
    CGFloat(min(clamp01((t - start) / ramp), clamp01((end - t) / ramp)))
}
func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .monospacedSystemFont(ofSize: size, weight: weight) }
func sans(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight) }

// MARK: - The script as data

struct Layout {
    let name: String
    let width: CGFloat
    let height: CGFloat
    var tall: Bool { height > width }
    /// Where screenshots go.
    var content: CGRect { tall ? CGRect(x: 40, y: 380, width: 1000, height: 1250) : CGRect(x: 120, y: 50, width: 1680, height: 860) }
    var captionCenterY: CGFloat { tall ? 1765 : 990 }
    var labelCenterY: CGFloat { 290 }   // tall only: the band above the picture
}

/// A crop of a screenshot: centre and width as fractions of the image; the height follows the frame.
struct Crop { var cx: CGFloat; var cy: CGFloat; var w: CGFloat }
let full = Crop(cx: 0.5, cy: 0.5, w: 1)

enum Overlay {
    /// A word, outlined in the accent colour from `at` seconds into the shot (image pixels).
    case highlight(CGRect, at: Double)
    /// A tinted paragraph that pulses once (wide at `wideAt`, tall at `tallAt`).
    case pulse(CGRect, wideAt: Double, tallAt: Double)
}

struct Shot {
    let file: String
    let wide: (Crop, Crop)
    let tall: (Crop, Crop)
    /// Tall layout shows the whole width (letterboxed) instead of filling the frame.
    var tallFits = false
    var overlays: [Overlay] = []
}

enum Visual { case raw, key(pressAt: Double), image(Shot), endCard }
struct Segment { let start: Double; let end: Double; let visual: Visual }
struct Caption { let start: Double; let end: Double; let text: String }
enum LabelKind { case pill(String), big(String, String), row([String], [Double]) }
struct Label { let start: Double; let end: Double; let kind: LabelKind }

struct Cut {
    let name: String
    let duration: Double
    let typeStart: Double
    let typeEnd: Double
    let segments: [Segment]
    let captions: [Caption]
    let labels: [Label]
    let nameAt: Double
    let addressAt: Double
}

let rawMarkdown = """
# Release notes

| Feature | Status |
| ------- | ------ |
| Export  | Done   |

```mermaid
flowchart LR
  A[Draft] --> B[Page]
```
"""

let viewer = Shot(file: "02-viewer-dark.png", wide: (full, Crop(cx: 0.5, cy: 0.42, w: 0.88)),
                  tall: (Crop(cx: 0.43, cy: 0.42, w: 0.42), Crop(cx: 0.43, cy: 0.40, w: 0.38)))
let diagrams = Shot(file: "04-diagrams-dark.png", wide: (full, Crop(cx: 0.52, cy: 0.42, w: 0.9)),
                    tall: (Crop(cx: 0.56, cy: 0.42, w: 0.533), Crop(cx: 0.57, cy: 0.40, w: 0.48)))
let editor = Shot(file: "19-editor-dark.png", wide: (full, Crop(cx: 0.5, cy: 0.33, w: 0.9)),
                  tall: (Crop(cx: 0.48, cy: 0.3, w: 0.36), Crop(cx: 0.48, cy: 0.24, w: 0.32)),
                  overlays: [.highlight(CGRect(x: 1266, y: 318, width: 128, height: 38), at: 1.0),     // "rendered" in the source
                             .highlight(CGRect(x: 1660, y: 302, width: 138, height: 46), at: 2.0)])    // and on the page
let folder = Shot(file: "24-folder-window.png", wide: (full, Crop(cx: 0.4, cy: 0.4, w: 0.9)),
                  tall: (Crop(cx: 0.3, cy: 0.5, w: 0.5), Crop(cx: 0.3, cy: 0.45, w: 0.45)))
let search = Shot(file: "26-search-pane.png", wide: (full, Crop(cx: 0.35, cy: 0.42, w: 0.9)),
                  tall: (Crop(cx: 0.28, cy: 0.5, w: 0.5), Crop(cx: 0.27, cy: 0.45, w: 0.45)))
let pdf = Shot(file: "15-pdf-export.png", wide: (full, Crop(cx: 0.5, cy: 0.5, w: 0.94)),
               tall: (Crop(cx: 0.18, cy: 0.5, w: 0.34), Crop(cx: 0.5, cy: 0.5, w: 0.34)))
let compare = Shot(file: "32-compare-rendered.png", wide: (full, Crop(cx: 0.5, cy: 0.56, w: 0.92)),
                   tall: (full, Crop(cx: 0.5, cy: 0.56, w: 0.7)), tallFits: true,
                   overlays: [.pulse(CGRect(x: 52, y: 762, width: 986, height: 100), wideAt: 1.0, tallAt: 1.0),
                              .pulse(CGRect(x: 1154, y: 762, width: 984, height: 100), wideAt: 1.0, tallAt: 1.0)])
let grid = Shot(file: "test-cases-dark.png", wide: (Crop(cx: 0.46, cy: 0.46, w: 0.85), Crop(cx: 0.54, cy: 0.54, w: 0.85)),
                tall: (Crop(cx: 0.27, cy: 0.47, w: 0.5), Crop(cx: 0.73, cy: 0.53, w: 0.5)))

let mainCut = Cut(
    name: "50s", duration: 50, typeStart: 0.3, typeEnd: 3.0,
    segments: [
        Segment(start: 0, end: 6.0, visual: .raw),
        Segment(start: 6.0, end: 7.1, visual: .key(pressAt: 7.0)),
        Segment(start: 7.1, end: 10.7, visual: .image(viewer)),
        Segment(start: 10.7, end: 14.3, visual: .image(diagrams)),
        Segment(start: 14.3, end: 19.5, visual: .image(editor)),
        Segment(start: 19.5, end: 22.0, visual: .image(folder)),
        Segment(start: 22.0, end: 24.7, visual: .image(search)),
        Segment(start: 24.7, end: 31.0, visual: .image(pdf)),
        Segment(start: 31.0, end: 35.8, visual: .image(compare)),
        Segment(start: 35.8, end: 44.0, visual: .image(grid)),
        Segment(start: 44.0, end: 50.0, visual: .endCard),
    ],
    captions: [
        Caption(start: 0.3, end: 3.3, text: "This is a Markdown file."),
        Caption(start: 3.6, end: 5.9, text: "Your Mac thinks this is fine."),
        Caption(start: 6.1, end: 7.6, text: "Press Space."),
        Caption(start: 7.7, end: 9.6, text: "Now it is a page."),
        Caption(start: 9.7, end: 11.9, text: "Tables, diagrams, math."),
        Caption(start: 12.0, end: 14.2, text: "The way GitHub would show it."),
        Caption(start: 14.6, end: 19.3, text: "Change one word, and the file changes by one word."),
        Caption(start: 19.7, end: 21.4, text: "Open the whole folder."),
        Caption(start: 21.5, end: 24.5, text: "Search it. Check every link."),
        Caption(start: 24.9, end: 27.5, text: "And when someone asks for a Word document,"),
        Caption(start: 27.6, end: 30.8, text: "you can stay calm."),
        Caption(start: 31.2, end: 33.4, text: "Compare it with your last commit."),
        Caption(start: 33.5, end: 35.6, text: "Side by side."),
        Caption(start: 36.0, end: 39.6, text: "737 test documents, checked against GitHub."),
        Caption(start: 39.7, end: 41.4, text: "733 match."),
        Caption(start: 41.5, end: 43.8, text: "The other four are written down."),
        Caption(start: 44.4, end: 49.6, text: "Proofsheet. Free. Open source. For the Mac."),
    ],
    labels: [
        Label(start: 15.0, end: 19.3, kind: .pill("Saves only what you typed")),
        Label(start: 25.3, end: 30.9, kind: .row(["PDF", "HTML", "EPUB", "Word"], [25.3, 25.8, 26.3, 27.6])),
        Label(start: 39.7, end: 43.9, kind: .big("733", " of 737")),
    ],
    nameAt: 44.3, addressAt: 45.6)

let shortCut = Cut(
    name: "15s", duration: 15, typeStart: 0.2, typeEnd: 2.3,
    segments: [
        Segment(start: 0, end: 3.0, visual: .raw),
        Segment(start: 3.0, end: 4.1, visual: .key(pressAt: 4.0)),
        Segment(start: 4.1, end: 6.8, visual: .image(viewer)),
        Segment(start: 6.8, end: 9.0, visual: .image(diagrams)),
        Segment(start: 9.0, end: 12.0, visual: .image(pdf)),
        Segment(start: 12.0, end: 15.0, visual: .endCard),
    ],
    captions: [
        Caption(start: 0.2, end: 2.9, text: "This is a Markdown file."),
        Caption(start: 3.1, end: 4.9, text: "Press Space."),
        Caption(start: 5.0, end: 8.9, text: "Now it is a page."),
        Caption(start: 9.1, end: 11.9, text: "PDF, HTML, EPUB, Word."),
        Caption(start: 12.2, end: 14.9, text: "Free. Open source. For the Mac."),
    ],
    labels: [Label(start: 9.3, end: 11.95, kind: .row(["PDF", "HTML", "EPUB", "Word"], [9.3, 9.7, 10.1, 10.7]))],
    nameAt: 12.1, addressAt: 12.8)

// MARK: - Assets

final class Assets {
    let root: URL
    var images: [String: CGImage] = [:]
    init(root: URL) { self.root = root }

    func image(_ name: String) -> CGImage {
        if let cached = images[name] { return cached }
        let candidates = ["docs/images/\(name)", "marketing/launch-video/assets/\(name)", name]
        for candidate in candidates {
            let url = root.appending(path: candidate)
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                images[name] = image
                return image
            }
        }
        fatalError("Missing image \(name)")
    }
    var icon: CGImage { image("Design/Icons/AppIcon.appiconset/icon_512x512@2x.png") }
}

// MARK: - Drawing

struct Frame {
    let ctx: CGContext
    let layout: Layout
    let assets: Assets
    let cut: Cut
    let t: Double
    let captions: Bool

    func draw() {
        ctx.translateBy(x: 0, y: layout.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        ctx.interpolationQuality = .high
        ctx.setFillColor(background.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: layout.width, height: layout.height))

        let segment = cut.segments.last { t >= $0.start } ?? cut.segments[0]
        var picture: CGRect?
        switch segment.visual {
        case .raw:
            drawRaw(alpha: 1)
        case .key(let pressAt):
            drawRaw(alpha: 0.3)
            drawKey(pressed: t >= pressAt, appear: ease((t - segment.start) / 0.2))
        case .image(let shot):
            picture = drawShot(shot, local: t - segment.start, length: segment.end - segment.start)
        case .endCard:
            drawEndCard(local: t - segment.start)
        }
        for label in cut.labels where t >= label.start - 0.01 && t <= label.end + 0.2 {
            drawLabel(label, picture: picture ?? layout.content)
        }
        if captions, let caption = cut.captions.first(where: { t >= $0.start && t <= $0.end }) {
            drawCaption(caption.text, alpha: fade(t, caption.start, caption.end, 0.12))
        }
    }

    // Shots 1–3: the raw file typing itself out, then the Space key.
    func drawRaw(alpha: CGFloat) {
        let size: CGFloat = layout.tall ? 42 : 40
        let font = mono(size)
        let lineHeight = size * 1.45
        let charWidth = ("M" as NSString).size(withAttributes: [.font: font]).width
        let lines = rawMarkdown.components(separatedBy: "\n")
        let longest = CGFloat(lines.map(\.count).max() ?? 0)
        let x = layout.tall ? 110 : (layout.width - longest * charWidth) / 2
        let y = (layout.height - CGFloat(lines.count) * lineHeight) / 2 - (layout.tall ? 80 : 40)
        let total = rawMarkdown.count
        let typed = Int(Double(total) * clamp01((t - cut.typeStart) / (cut.typeEnd - cut.typeStart)))
        var remaining = typed
        var cursor = CGPoint(x: x, y: y)
        for (index, line) in lines.enumerated() {
            guard remaining >= 0 else { break }
            let shown = String(line.prefix(remaining))
            let top = y + CGFloat(index) * lineHeight
            NSAttributedString(string: shown, attributes: [.font: font, .foregroundColor: ink.withAlphaComponent(0.88 * alpha)])
                .draw(at: CGPoint(x: x, y: top))
            cursor = CGPoint(x: x + CGFloat(shown.count) * charWidth, y: top)
            remaining -= line.count + 1
        }
        let typing = t < cut.typeEnd + 0.05
        if alpha == 1 && (typing || Int(t * 2) % 2 == 0) {
            ctx.setFillColor(accent.cgColor)
            ctx.fill(CGRect(x: cursor.x + 2, y: cursor.y + size * 0.12, width: size * 0.55, height: size * 1.12))
        }
    }

    func drawKey(pressed: Bool, appear: Double) {
        let width: CGFloat = 620, height: CGFloat = 128, depth: CGFloat = 12
        let press: CGFloat = pressed ? depth - 3 : 0
        let x = (layout.width - width) / 2
        let y = layout.height / 2 - height / 2 + (layout.tall ? -60 : 0)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(appear))
        let base = CGPath(roundedRect: CGRect(x: x, y: y + depth, width: width, height: height), cornerWidth: 22, cornerHeight: 22, transform: nil)
        ctx.addPath(base); ctx.setFillColor(hex(0x16191e).cgColor); ctx.fillPath()
        let capRect = CGRect(x: x, y: y + press, width: width, height: height)
        let cap = CGPath(roundedRect: capRect, cornerWidth: 22, cornerHeight: 22, transform: nil)
        ctx.addPath(cap); ctx.setFillColor((pressed ? hex(0x262b33) : hex(0x2d333b)).cgColor); ctx.fillPath()
        ctx.addPath(cap); ctx.setStrokeColor(hex(0x444c56).cgColor); ctx.setLineWidth(2); ctx.strokePath()
        let label = NSAttributedString(string: "Space", attributes: [.font: mono(46, .medium), .foregroundColor: ink])
        let size = label.size()
        label.draw(at: CGPoint(x: capRect.midX - size.width / 2, y: capRect.midY - size.height / 2))
        ctx.restoreGState()
    }

    /// Draws the screenshot cropped and pushed in; returns where it landed.
    func drawShot(_ shot: Shot, local: Double, length: Double) -> CGRect {
        let image = assets.image(shot.file)
        let imageSize = CGSize(width: image.width, height: image.height)
        let (from, to) = layout.tall ? shot.tall : shot.wide
        let progress = clamp01(local / length)
        let crop = Crop(cx: lerp(from.cx, to.cx, progress), cy: lerp(from.cy, to.cy, progress), w: lerp(from.w, to.w, progress))

        let area = layout.content
        let aspect: CGFloat = layout.tall && !shot.tallFits ? area.width / area.height : imageSize.width / imageSize.height
        var dest = CGRect(origin: .zero, size: aspect > area.width / area.height
                          ? CGSize(width: area.width, height: area.width / aspect)
                          : CGSize(width: area.height * aspect, height: area.height))
        dest.origin = CGPoint(x: area.midX - dest.width / 2, y: area.midY - dest.height / 2)

        var cropWidth = crop.w * imageSize.width
        var cropHeight = cropWidth / aspect
        if cropHeight > imageSize.height { cropHeight = imageSize.height; cropWidth = cropHeight * aspect }
        let cropX = min(max(crop.cx * imageSize.width - cropWidth / 2, 0), imageSize.width - cropWidth)
        let cropY = min(max(crop.cy * imageSize.height - cropHeight / 2, 0), imageSize.height - cropHeight)
        let scale = dest.width / cropWidth
        func map(_ r: CGRect) -> CGRect {
            CGRect(x: dest.minX + (r.minX - cropX) * scale, y: dest.minY + (r.minY - cropY) * scale, width: r.width * scale, height: r.height * scale)
        }

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: dest, cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.clip()
        let drawn = map(CGRect(origin: .zero, size: imageSize))
        ctx.saveGState()
        ctx.translateBy(x: drawn.minX, y: drawn.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: drawn.size))
        ctx.restoreGState()

        for overlay in shot.overlays {
            switch overlay {
            case .highlight(let rect, let at):
                let alpha = CGFloat(ease((local - at) / 0.25))
                guard alpha > 0 else { continue }
                let r = map(rect).insetBy(dx: -6, dy: -4)
                let path = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.addPath(path); ctx.setFillColor(accent.withAlphaComponent(0.22 * alpha).cgColor); ctx.fillPath()
                ctx.addPath(path); ctx.setStrokeColor(accent.withAlphaComponent(alpha).cgColor); ctx.setLineWidth(3); ctx.strokePath()
            case .pulse(let rect, let wideAt, let tallAt):
                let at = layout.tall ? tallAt : wideAt
                let phase = clamp01((local - at) / 1.2)
                let alpha = CGFloat(sin(Double.pi * phase))
                guard alpha > 0 else { continue }
                let path = CGPath(roundedRect: map(rect), cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.addPath(path); ctx.setFillColor(amber.withAlphaComponent(0.32 * alpha).cgColor); ctx.fillPath()
                ctx.addPath(path); ctx.setStrokeColor(amber.withAlphaComponent(0.9 * alpha).cgColor); ctx.setLineWidth(3); ctx.strokePath()
            }
        }
        ctx.restoreGState()
        return dest
    }

    func pill(_ text: String, font: NSFont, color: NSColor, center: CGPoint, alpha: CGFloat) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color.withAlphaComponent(alpha)])
        let size = string.size()
        let rect = CGRect(x: center.x - size.width / 2 - 28, y: center.y - size.height / 2 - 14, width: size.width + 56, height: size.height + 28)
        let path = CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
        ctx.addPath(path); ctx.setFillColor(hex(0x161b22, 0.94 * alpha).cgColor); ctx.fillPath()
        ctx.addPath(path); ctx.setStrokeColor(accent.withAlphaComponent(0.55 * alpha).cgColor); ctx.setLineWidth(2); ctx.strokePath()
        string.draw(at: CGPoint(x: rect.minX + 28, y: rect.minY + 14))
    }

    func drawLabel(_ label: Label, picture: CGRect) {
        let alpha = fade(t, label.start, label.end + 0.2, 0.2)
        switch label.kind {
        case .pill(let text):
            let center = layout.tall ? CGPoint(x: layout.width / 2, y: layout.labelCenterY) : CGPoint(x: picture.midX, y: picture.maxY - 60)
            pill(text, font: mono(layout.tall ? 40 : 34, .medium), color: accent, center: center, alpha: alpha)
        case .big(let lead, let rest):
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: picture, cornerWidth: 14, cornerHeight: 14, transform: nil))
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.6 * alpha).cgColor); ctx.fillPath()
            ctx.restoreGState()
            let size: CGFloat = layout.tall ? 118 : 150
            let string = NSMutableAttributedString(string: lead, attributes: [.font: mono(size, .bold), .foregroundColor: accent.withAlphaComponent(alpha)])
            string.append(NSAttributedString(string: rest, attributes: [.font: mono(size, .bold), .foregroundColor: ink.withAlphaComponent(alpha)]))
            let measured = string.size()
            string.draw(at: CGPoint(x: picture.midX - measured.width / 2, y: picture.midY - measured.height / 2))
        case .row(let words, let times):
            let font = mono(layout.tall ? 44 : 54, .bold)
            let widths = words.map { NSAttributedString(string: $0, attributes: [.font: font]).size().width + 56 }
            let gap: CGFloat = layout.tall ? 22 : 34
            var x = (layout.width - widths.reduce(0, +) - gap * CGFloat(words.count - 1)) / 2
            let y = layout.tall ? layout.labelCenterY : picture.midY
            for (index, word) in words.enumerated() {
                let appear = ease((t - times[index]) / 0.28) * Double(fade(t, times[index], label.end + 0.2, 0.2))
                if appear > 0 {
                    let drop = CGFloat(1 - appear) * -36
                    pill(word, font: font, color: word == "Word" ? accent : ink, center: CGPoint(x: x + widths[index] / 2, y: y + drop), alpha: CGFloat(appear))
                }
                x += widths[index] + gap
            }
        }
    }

    // Shot 10: the icon, then "# Proofsheet for Markdown" setting piece by piece, then the address.
    func drawEndCard(local: Double) {
        let iconAlpha = CGFloat(ease(local / 0.35))
        func piece(_ start: Double) -> CGFloat { CGFloat(ease((t - start) / 0.25)) }
        let pound = piece(cut.nameAt), name = piece(cut.nameAt + 0.3), suffix = piece(cut.nameAt + 0.6), address = piece(cut.addressAt)
        let url = NSAttributedString(string: "brentferree.com/proofsheet", attributes: [.font: mono(layout.tall ? 46 : 46, .medium), .foregroundColor: accent.withAlphaComponent(address)])

        if layout.tall {
            let iconSize: CGFloat = 300
            drawIcon(CGRect(x: (layout.width - iconSize) / 2, y: 470, width: iconSize, height: iconSize), alpha: iconAlpha)
            let title = NSMutableAttributedString(string: "#", attributes: [.font: mono(118, .bold), .foregroundColor: coral.withAlphaComponent(pound)])
            title.append(NSAttributedString(string: " Proofsheet", attributes: [.font: sans(118, .bold), .foregroundColor: ink.withAlphaComponent(name)]))
            let titleSize = title.size()
            title.draw(at: CGPoint(x: (layout.width - titleSize.width) / 2, y: 830))
            let sub = NSAttributedString(string: "for Markdown", attributes: [.font: sans(72), .foregroundColor: muted.withAlphaComponent(suffix)])
            sub.draw(at: CGPoint(x: (layout.width - sub.size().width) / 2, y: 830 + titleSize.height + 4))
            url.draw(at: CGPoint(x: (layout.width - url.size().width) / 2, y: 1170))
        } else {
            let iconSize: CGFloat = 200
            let title = NSMutableAttributedString(string: "#", attributes: [.font: mono(100, .bold), .foregroundColor: coral.withAlphaComponent(pound)])
            title.append(NSAttributedString(string: " Proofsheet", attributes: [.font: sans(100, .bold), .foregroundColor: ink.withAlphaComponent(name)]))
            title.append(NSAttributedString(string: " for Markdown", attributes: [.font: sans(100), .foregroundColor: muted.withAlphaComponent(suffix)]))
            let titleSize = title.size()
            let rowWidth = iconSize + 44 + titleSize.width
            let x = (layout.width - rowWidth) / 2
            let centerY: CGFloat = 440
            drawIcon(CGRect(x: x, y: centerY - iconSize / 2, width: iconSize, height: iconSize), alpha: iconAlpha)
            title.draw(at: CGPoint(x: x + iconSize + 44, y: centerY - titleSize.height / 2))
            url.draw(at: CGPoint(x: (layout.width - url.size().width) / 2, y: centerY + 170))
        }
    }

    func drawIcon(_ rect: CGRect, alpha: CGFloat) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(assets.icon, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    func drawCaption(_ text: String, alpha: CGFloat) {
        // Keep the last two words together so a wrapped caption never ends on one word.
        var text = text
        if let space = text.lastIndex(of: " ") { text.replaceSubrange(space...space, with: "\u{00A0}") }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = 8
        let string = NSAttributedString(string: text, attributes: [
            .font: sans(layout.tall ? 54 : 46, .semibold), .foregroundColor: ink.withAlphaComponent(alpha),
            .paragraphStyle: paragraph, .shadow: shadow,
        ])
        let width: CGFloat = layout.tall ? 860 : 1640
        let bounds = string.boundingRect(with: CGSize(width: width, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        string.draw(with: CGRect(x: (layout.width - width) / 2, y: layout.captionCenterY - bounds.height / 2, width: width, height: bounds.height + 4),
                    options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

// MARK: - Output

func makeContext(_ layout: Layout, data: UnsafeMutableRawPointer?, bytesPerRow: Int) -> CGContext {
    CGContext(data: data, width: Int(layout.width), height: Int(layout.height), bitsPerComponent: 8, bytesPerRow: bytesPerRow,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}

func renderVideo(_ cut: Cut, _ layout: Layout, assets: Assets, captions: Bool, to url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: Int(layout.width), AVVideoHeightKey: Int(layout.height),
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                          AVVideoExpectedSourceFrameRateKey: fps, AVVideoMaxKeyFrameIntervalKey: fps * 2],
        AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let attributes = CVPixelBufferCreationAttributes(pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
                                                     size: CVImageSize(width: Int(layout.width), height: Int(layout.height)))
    let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
    try writer.start()
    writer.startSession(atSourceTime: .zero)
    let frames = Int(cut.duration * Double(fps))
    for index in 0..<frames {
        guard let pool = receiver.pixelBufferPool else { fatalError("No pixel buffer pool") }
        let mutable = try pool.makeMutablePixelBuffer()
        mutable.withUnsafeBuffer { buffer in
            CVPixelBufferLockBaseAddress(buffer, [])
            autoreleasepool {
                let ctx = makeContext(layout, data: CVPixelBufferGetBaseAddress(buffer), bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
                Frame(ctx: ctx, layout: layout, assets: assets, cut: cut, t: Double(index) / Double(fps), captions: captions).draw()
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
        }
        try await receiver.append(CVReadOnlyPixelBuffer(mutable), with: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
    }
    receiver.finish()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}

func renderStill(_ cut: Cut, _ layout: Layout, assets: Assets, at t: Double, to url: URL) {
    let ctx = makeContext(layout, data: nil, bytesPerRow: 0)
    Frame(ctx: ctx, layout: layout, assets: assets, cut: cut, t: t, captions: true).draw()
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
}

func timestamp(_ seconds: Double, srt: Bool) -> String {
    let ms = Int((seconds * 1000).rounded())
    if srt { return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000) }
    return String(format: "%d:%02d.%d", ms / 60_000, ms / 1000 % 60, ms / 100 % 10)
}

func writeSRT(_ cut: Cut, to url: URL) throws {
    let body = cut.captions.enumerated().map { index, caption in
        "\(index + 1)\n\(timestamp(caption.start, srt: true)) --> \(timestamp(caption.end, srt: true))\n\(caption.text)\n"
    }.joined(separator: "\n")
    try body.write(to: url, atomically: true, encoding: .utf8)
}

func voiceover(_ cuts: [Cut]) -> String {
    var text = """
    # Voiceover cue sheet

    Generated by `render.swift` from the same timings as the videos, so the captions burned into
    each video show exactly when to speak. Start each line on its time; finish before the next.
    The window is how long the caption stays up; a line that runs a little long can spill into the gap.

    Record one real Space key press for the moment the key goes down (the "Press Space" cue): one real
    click is worth more than music.

    """
    for cut in cuts {
        text += "\n## \(cut.name == "50s" ? "Main cut (50 seconds)" : "Short cut (15 seconds)")\n\n| Starts | Window | Line |\n| --- | --- | --- |\n"
        for caption in cut.captions {
            text += "| \(timestamp(caption.start, srt: false)) | \(String(format: "%.1f s", caption.end - caption.start)) | \(caption.text) |\n"
        }
        if cut.name == "50s" {
            text += "\nThe space key goes down at 0:07.0. The Word label lands at 0:27.6, on \"you can stay calm\": leave a short beat after \"Word document,\" so the label gets there first.\n"
        } else {
            text += "\nThe space key goes down at 0:04.0.\n"
        }
    }
    return text
}

// MARK: - Main

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    FileHandle.standardError.write("usage: render <repo root> <output dir> [--no-captions] [--stills <t> …]\n".data(using: .utf8)!)
    exit(2)
}
let assets = Assets(root: URL(fileURLWithPath: arguments[1]))
let output = URL(fileURLWithPath: arguments[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let layouts = [Layout(name: "16x9", width: 1920, height: 1080), Layout(name: "9x16", width: 1080, height: 1920)]

if let stillsIndex = arguments.firstIndex(of: "--stills") {
    for value in arguments[(stillsIndex + 1)...] {
        guard let t = Double(value) else { continue }
        for layout in layouts {
            let cut = t >= 100 ? shortCut : mainCut   // 100+ means the short cut at t − 100
            let time = t >= 100 ? t - 100 : t
            renderStill(cut, layout, assets: assets, at: time, to: output.appending(path: "still-\(cut.name)-\(layout.name)-\(value).png"))
        }
    }
    exit(0)
}

let captions = !arguments.contains("--no-captions")
let suffix = captions ? "" : "-no-captions"
for cut in [mainCut, shortCut] {
    for layout in layouts {
        let url = output.appending(path: "proofsheet-1.3-launch-\(cut.name)-\(layout.name)\(suffix).mp4")
        let started = Date()
        try await renderVideo(cut, layout, assets: assets, captions: captions, to: url)
        print("\(url.lastPathComponent) in \(String(format: "%.0f", Date().timeIntervalSince(started))) s")
    }
    try writeSRT(cut, to: output.appending(path: "proofsheet-1.3-launch-\(cut.name).srt"))
}
try voiceover([mainCut, shortCut]).write(to: output.appending(path: "VOICEOVER.md"), atomically: true, encoding: .utf8)
