import FlaccyCore
import ObjectiveC
import UIKit

/// How a theme reaches every label in the app, the system's own included: the
/// two setters a label's look goes through are intercepted, so the text color
/// the system calls "label" becomes the theme's and the system font becomes
/// the theme's face, wherever the label was made. A button's configuration is
/// intercepted the same way, for the title on a fill in the accent.
///
/// Nothing is intercepted until a theme other than Flaccy's own is first worn,
/// and under Flaccy's own every hook hands its argument straight through, so
/// the look every release shipped with is untouched.
@MainActor
enum ThemeHooks {

    private static var installed = false
    private static var dressing = false
    private static var faces = ThemeTypography.Faces()
    private static var epoch = 0

    private nonisolated(unsafe) static var baseFontKey: UInt8 = 0
    private nonisolated(unsafe) static var baseTextKey: UInt8 = 0
    private nonisolated(unsafe) static var epochKey: UInt8 = 0

    /// Starts dressing labels in `faces` and the theme's text colors, or stops
    /// when `dressing` is false. `epoch` marks the look, so a label that was
    /// off screen while it changed is brought up to date when it comes back.
    static func wear(dressing: Bool, faces: ThemeTypography.Faces, epoch: Int) {
        self.dressing = dressing
        self.faces = faces
        self.epoch = epoch
        if dressing { install() }
    }

    private static func exchange(_ type: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let from = class_getInstanceMethod(type, original),
              let to = class_getInstanceMethod(type, replacement) else { return }
        if class_addMethod(type, original, method_getImplementation(to), method_getTypeEncoding(to)) {
            class_replaceMethod(type, replacement, method_getImplementation(from), method_getTypeEncoding(from))
        } else {
            method_exchangeImplementations(from, to)
        }
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        exchange(UILabel.self, #selector(setter: UILabel.textColor), #selector(UILabel.flaccyThemed_setTextColor(_:)))
        exchange(UILabel.self, #selector(setter: UILabel.font), #selector(UILabel.flaccyThemed_setFont(_:)))
        exchange(
            UILabel.self, #selector(setter: UILabel.attributedText),
            #selector(UILabel.flaccyThemed_setAttributedText(_:))
        )
        exchange(UIView.self, #selector(UIView.didMoveToWindow), #selector(UIView.flaccyThemed_didMoveToWindow))
        exchange(
            UIButton.self, NSSelectorFromString("setConfiguration:"), #selector(UIButton.flaccyThemed_setConfiguration(_:))
        )
    }

    /// The color a label is given for `color`: the theme's for one of the
    /// system's four text colors, anything else as it is.
    static func textColor(for color: UIColor?) -> UIColor? {
        guard dressing, let color else { return color }
        return ThemedColor.replacing(color) ?? color
    }

    private static var appClasses: [ObjectIdentifier: Bool] = [:]

    /// Whether an object's class is one the app defines, remembered per
    /// class.
    private static func isApps(_ object: AnyObject) -> Bool {
        let type: AnyClass = Swift.type(of: object)
        let key = ObjectIdentifier(type)
        if let known = appClasses[key] { return known }
        let own = Bundle(for: type) == .main
        appClasses[key] = own
        return own
    }

    /// Whether a label belongs to the system's own chrome, which the system
    /// sizes for its own face: a tab bar, the iPad's floating tab bar and
    /// sidebar, a navigation bar's title and buttons, an alert, a text
    /// field's prompt. A wider face there cut "Library" and "Edit" short and
    /// ran a search field's prompt out of room, so chrome keeps the system's
    /// face and takes only the theme's colors. Chrome is told from content
    /// by who owns it: going up from the label, content meets one of the
    /// app's own views or view controllers first (the mini player is the
    /// app's even where it rides in the tab bar), chrome meets a container
    /// or a controller UIKit made.
    private static func keepsSystemFace(_ label: UILabel) -> Bool {
        var responder: UIResponder? = label
        var steps = 0
        while let current = responder, steps < 48 {
            if current is UITextField { return true }
            if let controller = current as? UIViewController {
                return controller is UITabBarController || controller is UINavigationController
                    || controller is UISplitViewController || !isApps(controller)
            }
            if isApps(current) { return false }
            responder = current.next
            steps += 1
        }
        return false
    }

    /// The font a label is given for `font`, remembering `font` itself on the
    /// label so another theme can start from it again.
    static func font(for font: UIFont?, on label: UILabel) -> UIFont? {
        guard let font else { return font }
        guard dressing, !faces.isSystem, !keepsSystemFace(label) else {
            objc_setAssociatedObject(label, &baseFontKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return font
        }
        objc_setAssociatedObject(label, &baseFontKey, font, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return ThemeTypography.themed(font, faces: faces)
    }

    /// `text` with every system font in it turned into the theme's face.
    private static func themed(_ text: NSAttributedString) -> NSAttributedString {
        let dressed = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? UIFont else { return }
            dressed.addAttribute(.font, value: ThemeTypography.themed(font, faces: faces), range: range)
        }
        return dressed
    }

    /// Whether a label's text carries fonts of its own, as a button's title
    /// or a line set in two weights does. Such a label is dressed run by run;
    /// giving it one font would flatten it.
    private static func hasOwnFonts(_ label: UILabel) -> Bool {
        guard let text = label.attributedText, text.length > 0 else { return false }
        var range = NSRange()
        let font = text.attribute(.font, at: 0, effectiveRange: &range) as? UIFont
        return range.length < text.length || (font != nil && font != label.font)
    }

    /// The attributed text a label is given for `text`, remembering `text`
    /// itself on the label so another theme can start from it again.
    static func attributedText(for text: NSAttributedString?, on label: UILabel) -> NSAttributedString? {
        guard dressing, !faces.isSystem, let text, text.length > 0, !keepsSystemFace(label) else {
            objc_setAssociatedObject(label, &baseTextKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return text
        }
        objc_setAssociatedObject(label, &baseTextKey, text.copy(), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return themed(text)
    }

    /// Dresses a label whose text carries its own fonts, or puts back the
    /// text it was given when the theme has no face of its own.
    private static func dressRuns(of label: UILabel) {
        let base = (objc_getAssociatedObject(label, &baseTextKey) as? NSAttributedString) ?? label.attributedText
        guard let base else { return }
        if dressing, !faces.isSystem, !keepsSystemFace(label) {
            objc_setAssociatedObject(label, &baseTextKey, base.copy(), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            label.flaccyThemed_setAttributedText(themed(base))
        } else if objc_getAssociatedObject(label, &baseTextKey) != nil {
            objc_setAssociatedObject(label, &baseTextKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            label.flaccyThemed_setAttributedText(base)
            measureAgain(label)
        }
    }

    /// Has whatever holds a label give it its room anew. The system's chrome is built before it is known to be chrome, so its
    /// labels are measured in the theme's face and then handed the system's back: a heading of the iPad's sidebar in Chinese,
    /// smaller in the face that is set narrow, ended in dots after its first word.
    private static func measureAgain(_ label: UILabel) {
        label.superview?.setNeedsLayout()
    }

    /// Brings one view up to the look that is on: a label gets the theme's
    /// text color and face, a cover its shape, and anything with a themed
    /// corner its radius. A view already at this epoch is left alone.
    static func dress(_ view: UIView) {
        guard installed else { return }
        let seen = (objc_getAssociatedObject(view, &epochKey) as? Int) ?? 0
        guard seen != epoch else { return }
        objc_setAssociatedObject(view, &epochKey, epoch, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        view.layer.reapplyThemedCornerRadius()
        view.coverShaper?.shape()
        if view is UITableView || view is UICollectionView { dressGround(of: view) }
        if let row = view as? any PaintedRow { dressRow(row) }
        if let button = view as? UIButton { dressFill(of: button) }
        guard let label = view as? UILabel else { return }
        if dressing, let themed = ThemedColor.replacing(label.textColor) {
            label.flaccyThemed_setTextColor(themed)
        }
        if objc_getAssociatedObject(label, &baseTextKey) != nil || hasOwnFonts(label) {
            dressRuns(of: label)
            return
        }
        let base = (objc_getAssociatedObject(label, &baseFontKey) as? UIFont) ?? label.font
        guard let base else { return }
        if dressing, !faces.isSystem, !keepsSystemFace(label) {
            objc_setAssociatedObject(label, &baseFontKey, base, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            label.flaccyThemed_setFont(ThemeTypography.themed(base, faces: faces))
        } else if objc_getAssociatedObject(label, &baseFontKey) != nil {
            objc_setAssociatedObject(label, &baseFontKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            label.flaccyThemed_setFont(base)
            measureAgain(label)
        }
    }

    /// Dresses a button that was given another configuration: now when it is on
    /// screen, else when it comes back.
    static func dressAgain(_ button: UIButton) {
        if button.window == nil {
            objc_setAssociatedObject(button, &epochKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        } else {
            dressFill(of: button)
        }
    }

    /// Gives a button filled with the accent a title that reads on it. The
    /// system sets such a title in white, which a theme's bright accent
    /// washes out; a button the app gave a title color of its own is left
    /// alone, and the system's white comes back once no theme paints.
    private static func dressFill(of button: UIButton) {
        guard var configuration = button.configuration else { return }
        let isDressed = configuration.baseForegroundColor == .flaccyOnAccent
        guard isDressed || configuration.baseForegroundColor == nil else { return }
        let needsDressing = dressing && ThemePalettes.isPainting && isFilledWithTheAccent(button, configuration)
        guard needsDressing != isDressed else { return }
        configuration.baseForegroundColor = needsDressing ? .flaccyOnAccent : nil
        button.configuration = configuration
    }

    /// A button that is switched off is gray for now, so its fill is asked of
    /// a stand-in that is switched on.
    private static func isFilledWithTheAccent(_ button: UIButton, _ configuration: UIButton.Configuration) -> Bool {
        let traits = button.traitCollection
        let accent = button.tintColor.resolvedColor(with: traits)
        switchedOn.tintColor = accent
        return configuration.updated(for: switchedOn).background.backgroundColor?.resolvedColor(with: traits) == accent
    }

    private static let switchedOn = UIButton()

    /// Gives a list that stands on one of the system's grounds the theme's.
    private static func dressGround(of list: UIView) {
        guard dressing, let ground = list.backgroundColor, let themed = ThemedColor.replacing(ground) else { return }
        list.backgroundColor = themed
    }

    /// Gives a list's row the theme's page or card color. The system paints a row with colors of its own that
    /// nothing else can reach, so its color is exchanged where the row's background is drawn, and the gray of a
    /// pressed row stays. A row the app colored itself is left alone.
    private static func dressRow(_ row: any PaintedRow) {
        guard dressing else { return }
        if let painted = row.backgroundColor {
            if let themed = ThemedColor.ground(like: painted) { row.backgroundColor = themed }
            return
        }
        var background = row.backgroundConfiguration ?? row.defaultBackgroundConfiguration()
        guard background.backgroundColorTransformer == nil else { return }
        background.backgroundColorTransformer = rowGround
        row.backgroundConfiguration = background
    }

    private static let rowGround = UIConfigurationColorTransformer { ThemedColor.ground(like: $0) ?? $0 }

    /// Dresses everything on screen.
    static func dressEverything(in windows: [UIWindow]) {
        guard installed else { return }
        func walk(_ view: UIView) {
            dress(view)
            view.subviews.forEach(walk)
        }
        windows.forEach(walk)
    }
}

/// A row the system paints: one of a table, or of a list in a collection view.
private protocol PaintedRow: UIView {
    var backgroundConfiguration: UIBackgroundConfiguration? { get set }
    func defaultBackgroundConfiguration() -> UIBackgroundConfiguration
}

extension UITableViewCell: PaintedRow {}
extension UICollectionViewListCell: PaintedRow {}

extension UILabel {

    @objc dynamic func flaccyThemed_setTextColor(_ color: UIColor?) {
        flaccyThemed_setTextColor(ThemeHooks.textColor(for: color))
    }

    @objc dynamic func flaccyThemed_setFont(_ font: UIFont?) {
        flaccyThemed_setFont(ThemeHooks.font(for: font, on: self))
    }

    @objc dynamic func flaccyThemed_setAttributedText(_ text: NSAttributedString?) {
        flaccyThemed_setAttributedText(ThemeHooks.attributedText(for: text, on: self))
    }
}

extension UIButton {

    @objc dynamic func flaccyThemed_setConfiguration(_ configuration: AnyObject?) {
        flaccyThemed_setConfiguration(configuration)
        ThemeHooks.dressAgain(self)
    }
}

extension UIView {

    @objc dynamic func flaccyThemed_didMoveToWindow() {
        flaccyThemed_didMoveToWindow()
        if window != nil { ThemeHooks.dress(self) }
    }
}
