import Foundation
import QuickLook
import UIKit

/// 첨부 파일 프리뷰 항목: 캐시 파일 URL과 원래 파일 이름(제목)을 함께 넘긴다.
final class PreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    let previewItemTitle: String?

    init(url: URL, title: String) {
        previewItemURL = url
        previewItemTitle = title
    }
}

/// QLPreviewController를 앱의 가장 위 화면에서 전체 화면으로 띄운다.
/// 사진은 핀치 확대, PDF는 스크롤·확대, 오른쪽 위 공유 버튼으로 공유 / 굿노트로 열기가 1탭.
final class PreviewPresenter: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    static let shared = PreviewPresenter()
    private var item: PreviewItem?

    func present(url: URL, title: String) {
        item = PreviewItem(url: url, title: title)
        guard let top = Self.topViewController() else { return }
        if let existing = top.presentedViewController as? QLPreviewController {
            existing.reloadData()
            return
        }
        let controller = QLPreviewController()
        controller.dataSource = self
        controller.delegate = self
        top.present(controller, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        item == nil ? 0 : 1
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        item ?? PreviewItem(url: URL(fileURLWithPath: "/"), title: "")
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            if presented is QLPreviewController { break }
            top = presented
        }
        return top
    }
}
