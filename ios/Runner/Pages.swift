import PDFKit
import QuickLook
import QuickLookThumbnailing
import UIKit

/// Pictures of files, and the system's own viewer for them.
enum Pages {
  static func thumbnail(_ path: String, _ size: Int, _ done: @escaping (Data?) -> Void) {
    let r = QLThumbnailGenerator.Request(
      fileAt: URL(fileURLWithPath: path), size: CGSize(width: size, height: size), scale: 1, representationTypes: .thumbnail)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { rep, _ in
      let png = rep?.uiImage.pngData()
      DispatchQueue.main.async { done(png) }
    }
  }

  /// A PDF with a password gives nil.
  private static func open(_ path: String) -> PDFDocument? {
    guard let pdf = PDFDocument(url: URL(fileURLWithPath: path)), !pdf.isLocked else { return nil }
    return pdf
  }

  private static func size(_ page: PDFPage) -> CGSize {
    let s = page.bounds(for: .cropBox).size
    return page.rotation % 180 == 0 ? s : CGSize(width: s.height, height: s.width)
  }

  /// Width and height of every page, one after the other, in points.
  static func sizes(_ path: String) -> [Double]? {
    guard let pdf = open(path) else { return nil }
    return (0..<pdf.pageCount).flatMap { i -> [Double] in
      let s = pdf.page(at: i).map(size) ?? CGSize(width: 595, height: 842)
      return [Double(s.width), Double(s.height)]
    }
  }

  static func page(_ path: String, _ index: Int, _ width: Int) -> Data? {
    guard let page = open(path)?.page(at: index) else { return nil }
    let s = size(page)
    guard s.width > 0, s.height > 0 else { return nil }
    let most: CGFloat = 12_000_000
    let scale = min(CGFloat(width) / s.width, (most / (s.width * s.height)).squareRoot())
    let f = UIGraphicsImageRendererFormat()
    f.scale = 1
    f.opaque = true
    let out = CGSize(width: max(1, (s.width * scale).rounded(.down)), height: max(1, (s.height * scale).rounded(.down)))
    return UIGraphicsImageRenderer(size: out, format: f).pngData { c in
      UIColor.white.setFill()
      c.fill(CGRect(origin: .zero, size: out))
      // A PDF counts from the bottom up.
      c.cgContext.translateBy(x: 0, y: out.height)
      c.cgContext.scaleBy(x: scale, y: -scale)
      page.draw(with: .cropBox, to: c.cgContext)
    }
  }
}

/// Shows one file in Quick Look, where it can also be shared.
final class Viewer: QLPreviewController, QLPreviewControllerDataSource {
  private var file = URL(fileURLWithPath: "/")

  static func of(_ url: URL) -> Viewer? {
    guard QLPreviewController.canPreview(url as NSURL) else { return nil }
    let v = Viewer()
    v.file = url
    v.dataSource = v
    return v
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { file as NSURL }
}
