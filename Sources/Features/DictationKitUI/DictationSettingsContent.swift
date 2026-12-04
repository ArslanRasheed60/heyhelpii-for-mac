import DictationKit
import SwiftUI

/// The dictation settings page's content, inside the app's settings scaffold. The toggle and the `Add` button are plain
/// stand-ins until the app shell passes its `HelpiiGelSwitch` and `HelpiiGelButton`. None of this has been compared on
/// screen.
public struct DictationSettingsContent: View {
    @ObservedObject private var model: DictationSettingsModel

    public enum Section: Hashable, Sendable { case dictionary, language }
    public static let sectionOrder: [Section] = [.dictionary, .language]

    public init(model: DictationSettingsModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Self.sectionOrder, id: \.self) { section in
                switch section {
                case .dictionary:
                    group(title: DictationCopy.settingsDictionarySection, footnote: DictationCopy.settingsDictionaryFootnote) {
                        dictionaryCard
                    }
                case .language:
                    group(title: DictationCopy.settingsLanguageSection, footnote: DictationCopy.settingsLanguageFootnote) {
                        autoDetectRow
                        Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 14)
                        languagePicker
                    }
                }
            }
        }
        .onAppear { model.pageAppeared() }
    }

    private func group<Content: View>(title: String, footnote: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .kerning(1)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0, content: content)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            Text(footnote)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private var autoDetectRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(DictationCopy.settingsAutoDetectTitle)
                    .font(.system(size: 13, weight: .medium))
                Text(DictationCopy.settingsAutoDetectSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle(DictationCopy.settingsAutoDetectTitle, isOn: Binding(get: { model.isAutoDetectEnabled }, set: { model.setAutoDetect($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var languagePicker: some View {
        VStack(spacing: 10) {
            searchField
            if let empty = model.emptyResultsText {
                Text(empty)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(model.visibleLanguages) { language in
                        DictationLanguageCell(
                            language: language,
                            isSelected: model.isSelected(language),
                            hasLocalRecognizer: model.isLanguageAvailableLocally(language)
                        ) {
                            model.selectLanguage(language)
                        }
                    }
                }
            }
        }
        .padding(14)
        .opacity(model.languageListOpacity)
        .allowsHitTesting(model.isLanguageListEnabled)
        .animation(.easeOut(duration: DictationSettingsModel.dimAnimationDuration), value: model.isLanguageListEnabled)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField(DictationCopy.settingsSearchPlaceholder, text: $model.languageSearchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !model.languageSearchText.isEmpty {
                Button {
                    model.languageSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.07)))
    }

    private var dictionaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField(DictationCopy.settingsAddWordPlaceholder, text: $model.draftWord)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.07)))
                    .onSubmit { model.addDraftWord() }
                Button(DictationCopy.settingsAddWordButton) { model.addDraftWord() }
                    .opacity(model.addButtonOpacity)
            }
            if !model.words.isEmpty {
                DictationFlowLayout(spacing: 6) {
                    ForEach(model.words, id: \.self) { word in
                        DictationWordChip(word: word) { model.removeWord(word) }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DictationLanguageCell: View {
    let language: DictationLanguage
    let isSelected: Bool
    let hasLocalRecognizer: Bool
    let action: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.displayName)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                    if let native = language.nativeName {
                        Text(native)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .frame(minHeight: 54)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(isSelected ? 0.09 : isHovered ? 0.07 : 0.04)))
            .contentShape(RoundedRectangle(cornerRadius: 9))
            .opacity(hasLocalRecognizer ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(language.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct DictationWordChip: View {
    let word: String
    let onDelete: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Text(word)
                .font(.system(size: 11.5, weight: .medium))
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(Capsule().fill(Color.primary.opacity(isHovered ? 0.12 : 0.08)))
        .onHover { isHovered = $0 }
    }
}

/// Left-to-right wrapping. Settings gives the spacing, 6.
struct DictationFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews: subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let origins = arrange(subviews: subviews, width: bounds.width).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }
        return (origins, CGSize(width: usedWidth, height: y + rowHeight))
    }
}
