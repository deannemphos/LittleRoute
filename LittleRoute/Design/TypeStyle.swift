import SwiftUI

enum TypeStyle {
    case display, displaySmall, heading, label, time, body, sub, caption, chip, chipOn

    enum Weight: String {
        case light = "PlusJakartaSans-Regular_Light"
        case regular = "PlusJakartaSans-Regular"
        case bold = "PlusJakartaSans-Regular_Bold"

        func adapted(boldText: Bool, increasedContrast: Bool) -> Weight {
            switch self {
            case .light: boldText || increasedContrast ? .regular : .light
            case .regular: boldText ? .bold : .regular
            case .bold: .bold
            }
        }
    }

    var weight: Weight {
        switch self {
        case .display, .displaySmall, .heading, .label, .time, .chipOn: .bold
        case .body, .chip: .regular
        case .sub, .caption: .light
        }
    }

    var size: CGFloat {
        switch self {
        case .display: 44
        case .displaySmall: 36
        case .heading: 19
        case .body: 16
        case .label, .sub: 15
        case .chip, .chipOn: 14
        case .time, .caption: 13
        }
    }

    var lineHeight: CGFloat {
        switch self {
        case .display: 48
        case .displaySmall: 40
        case .heading, .body: 24
        case .label, .sub: 20
        case .chip, .chipOn: 18
        case .time, .caption: 16
        }
    }

    /// In ems.
    var tracking: CGFloat {
        switch self {
        case .display, .displaySmall: -0.045
        case .heading: -0.015
        case .label: -0.005
        default: 0
        }
    }

    var textStyle: Font.TextStyle {
        switch self {
        case .display, .displaySmall: .largeTitle
        case .heading: .title3
        case .body: .callout
        case .label, .sub, .chip, .chipOn: .subheadline
        case .time, .caption: .footnote
        }
    }

    var font: Font { .custom(weight.rawValue, size: size, relativeTo: textStyle) }
}

extension View {
    func type(_ style: TypeStyle, weight: TypeStyle.Weight? = nil) -> some View {
        modifier(TypeStyleModifier(style, weight: weight ?? style.weight))
    }
}

private struct TypeStyleModifier: ViewModifier {
    /// Ascent plus descent of Plus Jakarta Sans, in ems.
    private static let naturalLineHeight: CGFloat = 1.26
    private let style: TypeStyle
    private let weight: TypeStyle.Weight
    @ScaledMetric private var size: CGFloat
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ style: TypeStyle, weight: TypeStyle.Weight) {
        self.style = style
        self.weight = weight
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.textStyle)
    }

    func body(content: Content) -> some View {
        let leading = style.lineHeight / style.size * size - Self.naturalLineHeight * size
        let weight = self.weight.adapted(boldText: legibilityWeight == .bold, increasedContrast: contrast == .increased)
        let font = Font.custom(weight.rawValue, fixedSize: size)
        content
            .font(style == .time ? font.monospacedDigit() : font)
            .tracking(style.tracking * size)
            .lineSpacing(max(0, leading))
            .padding(.vertical, leading / 2)
    }
}
