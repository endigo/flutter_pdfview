import PDFKit
import UIKit

/// The app's own actions on iOS 13 to 15, which show `UIMenuController` for
/// selected text. The whole app shares it, and it tells items apart only by their
/// selector.
extension FPVPDFView {
    private static let selectorPrefix = "fpvPerformSelectionAction"

    /// Call it when the actions change. An open menu would run the wrong ones.
    func resetMenuController() {
        if #available(iOS 16.0, *) { return }
        UIMenuController.shared.hideMenu()
        addActionsToMenuController()
    }

    /// Call it when text was selected: another viewer may have set its own actions.
    func addActionsToMenuController() {
        if #available(iOS 16.0, *) { return }
        let menu = UIMenuController.shared
        let othersItems = (menu.menuItems ?? []).filter { Self.selectionActionIndex(of: $0.action) == nil }
        menu.menuItems = othersItems + selectionActions.enumerated().map { index, title in
            UIMenuItem(title: title, action: Self.selector(forSelectionActionAt: index))
        }
    }

    /// Whether the item for the action at `index` is the one of this viewer.
    func menuShowsOwnAction(at index: Int) -> Bool {
        guard selectionActions.indices.contains(index) else { return false }
        return UIMenuController.shared.menuItems?.contains {
            $0.title == selectionActions[index] && Self.selectionActionIndex(of: $0.action) == index
        } == true
    }

    /// The position in `selectionActions` of the action `selector` stands for.
    static func selectionActionIndex(of selector: Selector) -> Int? {
        let name = selector.description
        guard name.hasPrefix(selectorPrefix) else { return nil }
        return Int(name.dropFirst(selectorPrefix.count).dropLast())
    }

    private static func selector(forSelectionActionAt index: Int) -> Selector {
        let selector = NSSelectorFromString("\(selectorPrefix)\(index):")
        if !instancesRespond(to: selector) {
            let perform: @convention(block) (FPVPDFView, Any?) -> Void = { view, _ in
                guard view.selectionActions.indices.contains(index) else { return }
                view.onSelectionAction?(index, view.selectionActions[index])
            }
            class_addMethod(self, selector, imp_implementationWithBlock(perform), "v@:@")
        }
        return selector
    }
}
