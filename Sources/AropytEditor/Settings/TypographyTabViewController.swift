import AppKit

final class TypographyTabViewController: NSViewController {
    private let preferences: TypographyPreferences

    private let titleLabel = NSTextField(labelWithString: "")
    private let fontSectionLabel = NSTextField(labelWithString: "")
    private let sizeSectionLabel = NSTextField(labelWithString: "")
    private let shortcutHintLabel = NSTextField(wrappingLabelWithString: "")
    private let resetButton = NSButton(title: "", target: nil, action: nil)

    private let previewFontRowLabel = NSTextField(labelWithString: "")
    private let sourceFontRowLabel = NSTextField(labelWithString: "")
    private let previewLatinFontLabel = NSTextField(labelWithString: "")
    private let previewChineseFontLabel = NSTextField(labelWithString: "")
    private let sourceLatinFontLabel = NSTextField(labelWithString: "")
    private let sourceChineseFontLabel = NSTextField(labelWithString: "")

    private let previewLatinFontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let previewChineseFontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sourceLatinFontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sourceChineseFontPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let previewSizeRowLabel = NSTextField(labelWithString: "")
    private let sourceSizeRowLabel = NSTextField(labelWithString: "")
    private let previewLatinSizeLabel = NSTextField(labelWithString: "")
    private let previewChineseSizeLabel = NSTextField(labelWithString: "")
    private let sourceLatinSizeLabel = NSTextField(labelWithString: "")
    private let sourceChineseSizeLabel = NSTextField(labelWithString: "")

    private let previewLatinSizeValue = NSTextField(labelWithString: "")
    private let previewLatinSizeStepper = NSStepper()
    private let previewChineseSizeValue = NSTextField(labelWithString: "")
    private let previewChineseSizeStepper = NSStepper()
    private let sourceLatinSizeValue = NSTextField(labelWithString: "")
    private let sourceLatinSizeStepper = NSStepper()
    private let sourceChineseSizeValue = NSTextField(labelWithString: "")
    private let sourceChineseSizeStepper = NSStepper()

    init(preferences: TypographyPreferences = .shared) {
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        fontSectionLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        sizeSectionLabel.font = .systemFont(ofSize: 15, weight: .semibold)

        shortcutHintLabel.font = .systemFont(ofSize: 11)
        shortcutHintLabel.textColor = .secondaryLabelColor
        shortcutHintLabel.maximumNumberOfLines = 0

        resetButton.bezelStyle = .rounded
        resetButton.target = self
        resetButton.action = #selector(resetDefaults(_:))

        for label in [previewFontRowLabel, sourceFontRowLabel, previewSizeRowLabel, sourceSizeRowLabel] {
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.textColor = .labelColor
        }
        for label in [previewLatinFontLabel, previewChineseFontLabel, sourceLatinFontLabel, sourceChineseFontLabel,
                      previewLatinSizeLabel, previewChineseSizeLabel, sourceLatinSizeLabel, sourceChineseSizeLabel] {
            label.font = .systemFont(ofSize: 12, weight: .regular)
            label.textColor = .secondaryLabelColor
        }
        for valueLabel in [previewLatinSizeValue, previewChineseSizeValue, sourceLatinSizeValue, sourceChineseSizeValue] {
            valueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            valueLabel.alignment = .right
        }

        configureFontPopup(previewLatinFontPopup, action: #selector(previewLatinFontChanged(_:)), id: "typography.preview.latinFont")
        configureFontPopup(previewChineseFontPopup, action: #selector(previewChineseFontChanged(_:)), id: "typography.preview.chineseFont")
        configureFontPopup(sourceLatinFontPopup, action: #selector(sourceLatinFontChanged(_:)), id: "typography.source.latinFont")
        configureFontPopup(sourceChineseFontPopup, action: #selector(sourceChineseFontChanged(_:)), id: "typography.source.chineseFont")

        configureStepper(previewLatinSizeStepper, action: #selector(previewLatinSizeChanged(_:)), id: "typography.preview.latinSize")
        configureStepper(previewChineseSizeStepper, action: #selector(previewChineseSizeChanged(_:)), id: "typography.preview.chineseSize")
        configureStepper(sourceLatinSizeStepper, action: #selector(sourceLatinSizeChanged(_:)), id: "typography.source.latinSize")
        configureStepper(sourceChineseSizeStepper, action: #selector(sourceChineseSizeChanged(_:)), id: "typography.source.chineseSize")

        populateFontMenus()

        let previewFontPair = makeFontPairRow(
            rowLabel: previewFontRowLabel,
            latinLabel: previewLatinFontLabel,
            latinPopup: previewLatinFontPopup,
            chineseLabel: previewChineseFontLabel,
            chinesePopup: previewChineseFontPopup
        )
        let sourceFontPair = makeFontPairRow(
            rowLabel: sourceFontRowLabel,
            latinLabel: sourceLatinFontLabel,
            latinPopup: sourceLatinFontPopup,
            chineseLabel: sourceChineseFontLabel,
            chinesePopup: sourceChineseFontPopup
        )

        let previewSizePair = makeSizePairRow(
            rowLabel: previewSizeRowLabel,
            latinLabel: previewLatinSizeLabel,
            latinValue: previewLatinSizeValue,
            latinStepper: previewLatinSizeStepper,
            chineseLabel: previewChineseSizeLabel,
            chineseValue: previewChineseSizeValue,
            chineseStepper: previewChineseSizeStepper
        )
        let sourceSizePair = makeSizePairRow(
            rowLabel: sourceSizeRowLabel,
            latinLabel: sourceLatinSizeLabel,
            latinValue: sourceLatinSizeValue,
            latinStepper: sourceLatinSizeStepper,
            chineseLabel: sourceChineseSizeLabel,
            chineseValue: sourceChineseSizeValue,
            chineseStepper: sourceChineseSizeStepper
        )

        for subview in [titleLabel, fontSectionLabel, previewFontPair, sourceFontPair,
                        sizeSectionLabel, previewSizePair, sourceSizePair,
                        shortcutHintLabel, resetButton] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),

            fontSectionLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 24),
            fontSectionLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            fontSectionLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),

            previewFontPair.topAnchor.constraint(equalTo: fontSectionLabel.bottomAnchor, constant: 12),
            previewFontPair.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            previewFontPair.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),

            sourceFontPair.topAnchor.constraint(equalTo: previewFontPair.bottomAnchor, constant: 14),
            sourceFontPair.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            sourceFontPair.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),

            sizeSectionLabel.topAnchor.constraint(equalTo: sourceFontPair.bottomAnchor, constant: 28),
            sizeSectionLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            sizeSectionLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),

            previewSizePair.topAnchor.constraint(equalTo: sizeSectionLabel.bottomAnchor, constant: 12),
            previewSizePair.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            previewSizePair.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),

            sourceSizePair.topAnchor.constraint(equalTo: previewSizePair.bottomAnchor, constant: 12),
            sourceSizePair.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            sourceSizePair.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),

            shortcutHintLabel.topAnchor.constraint(equalTo: sourceSizePair.bottomAnchor, constant: 14),
            shortcutHintLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            shortcutHintLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),

            resetButton.topAnchor.constraint(equalTo: shortcutHintLabel.bottomAnchor, constant: 20),
            resetButton.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            resetButton.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -24),
        ])

        self.view = root

        applyLocalizedStrings()
        syncFromPreferences()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(preferencesDidChange(_:)),
            name: TypographyPreferences.didChangeNotification,
            object: preferences
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(languageDidChange(_:)),
            name: L10n.didChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func configureFontPopup(_ popup: NSPopUpButton, action: Selector, id: String) {
        popup.target = self
        popup.action = action
        popup.identifier = NSUserInterfaceItemIdentifier(id)
        popup.translatesAutoresizingMaskIntoConstraints = false
    }

    private func configureStepper(_ stepper: NSStepper, action: Selector, id: String) {
        stepper.minValue = TypographyPreferences.minimumFontSize
        stepper.maxValue = TypographyPreferences.maximumFontSize
        stepper.increment = TypographyPreferences.fontSizeStep
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = action
        stepper.identifier = NSUserInterfaceItemIdentifier(id)
        stepper.translatesAutoresizingMaskIntoConstraints = false
    }

    private func makeFontPairRow(
        rowLabel: NSTextField,
        latinLabel: NSTextField,
        latinPopup: NSPopUpButton,
        chineseLabel: NSTextField,
        chinesePopup: NSPopUpButton
    ) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        for view in [rowLabel, latinLabel, latinPopup, chineseLabel, chinesePopup] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        NSLayoutConstraint.activate([
            rowLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rowLabel.centerYAnchor.constraint(equalTo: latinPopup.centerYAnchor),
            rowLabel.widthAnchor.constraint(equalToConstant: 82),

            latinLabel.leadingAnchor.constraint(equalTo: rowLabel.trailingAnchor, constant: 8),
            latinLabel.centerYAnchor.constraint(equalTo: latinPopup.centerYAnchor),
            latinLabel.widthAnchor.constraint(equalToConstant: 52),

            latinPopup.leadingAnchor.constraint(equalTo: latinLabel.trailingAnchor, constant: 4),
            latinPopup.topAnchor.constraint(equalTo: container.topAnchor),
            latinPopup.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            latinPopup.widthAnchor.constraint(equalToConstant: 170),

            chineseLabel.leadingAnchor.constraint(equalTo: latinPopup.trailingAnchor, constant: 18),
            chineseLabel.centerYAnchor.constraint(equalTo: chinesePopup.centerYAnchor),
            chineseLabel.widthAnchor.constraint(equalToConstant: 52),

            chinesePopup.leadingAnchor.constraint(equalTo: chineseLabel.trailingAnchor, constant: 4),
            chinesePopup.centerYAnchor.constraint(equalTo: latinPopup.centerYAnchor),
            chinesePopup.widthAnchor.constraint(equalToConstant: 170),
            chinesePopup.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        return container
    }

    private func makeSizePairRow(
        rowLabel: NSTextField,
        latinLabel: NSTextField,
        latinValue: NSTextField,
        latinStepper: NSStepper,
        chineseLabel: NSTextField,
        chineseValue: NSTextField,
        chineseStepper: NSStepper
    ) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        for view in [rowLabel, latinLabel, latinValue, latinStepper, chineseLabel, chineseValue, chineseStepper] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        NSLayoutConstraint.activate([
            rowLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rowLabel.centerYAnchor.constraint(equalTo: latinStepper.centerYAnchor),
            rowLabel.widthAnchor.constraint(equalToConstant: 82),

            latinLabel.leadingAnchor.constraint(equalTo: rowLabel.trailingAnchor, constant: 8),
            latinLabel.centerYAnchor.constraint(equalTo: latinStepper.centerYAnchor),
            latinLabel.widthAnchor.constraint(equalToConstant: 52),

            latinValue.leadingAnchor.constraint(equalTo: latinLabel.trailingAnchor, constant: 4),
            latinValue.centerYAnchor.constraint(equalTo: latinStepper.centerYAnchor),
            latinValue.widthAnchor.constraint(equalToConstant: 44),

            latinStepper.leadingAnchor.constraint(equalTo: latinValue.trailingAnchor, constant: 6),
            latinStepper.topAnchor.constraint(equalTo: container.topAnchor),
            latinStepper.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            chineseLabel.leadingAnchor.constraint(equalTo: latinStepper.trailingAnchor, constant: 120),
            chineseLabel.centerYAnchor.constraint(equalTo: chineseStepper.centerYAnchor),
            chineseLabel.widthAnchor.constraint(equalToConstant: 52),

            chineseValue.leadingAnchor.constraint(equalTo: chineseLabel.trailingAnchor, constant: 4),
            chineseValue.centerYAnchor.constraint(equalTo: chineseStepper.centerYAnchor),
            chineseValue.widthAnchor.constraint(equalToConstant: 44),

            chineseStepper.leadingAnchor.constraint(equalTo: chineseValue.trailingAnchor, constant: 6),
            chineseStepper.centerYAnchor.constraint(equalTo: latinStepper.centerYAnchor),
            chineseStepper.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        return container
    }

    private func populateFontMenus() {
        let allFamilies = NSFontManager.shared.availableFontFamilies.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        let familySet = Set(allFamilies)

        let previewLatinRecommended = [
            "Avenir Next", "Helvetica Neue", "Charter", "Georgia", "Inter", "SF Pro", "Times New Roman",
        ].filter { familySet.contains($0) }

        let sourceLatinRecommended = [
            "Menlo", "SF Mono", "Monaco", "JetBrains Mono", "Fira Code", "Cascadia Code", "Courier New",
        ].filter { familySet.contains($0) }

        let chineseRecommended = [
            "PingFang SC", "Hiragino Sans GB", "Songti SC", "Kaiti SC", "STHeiti", "Heiti SC",
            "LXGW WenKai", "Noto Sans SC", "Source Han Sans SC",
        ].filter { familySet.contains($0) }

        fillPopup(previewLatinFontPopup, recommended: previewLatinRecommended, all: allFamilies)
        fillPopup(previewChineseFontPopup, recommended: chineseRecommended, all: allFamilies)
        fillPopup(sourceLatinFontPopup, recommended: sourceLatinRecommended, all: allFamilies)
        fillPopup(sourceChineseFontPopup, recommended: chineseRecommended, all: allFamilies)
    }

    private func fillPopup(_ popup: NSPopUpButton, recommended: [String], all: [String]) {
        popup.removeAllItems()
        let menu = popup.menu ?? NSMenu()
        popup.menu = menu

        if !recommended.isEmpty {
            for family in recommended {
                let item = NSMenuItem(title: family, action: nil, keyEquivalent: "")
                item.representedObject = family
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        for family in all {
            let item = NSMenuItem(title: family, action: nil, keyEquivalent: "")
            item.representedObject = family
            menu.addItem(item)
        }
    }

    private func selectFont(_ family: String, in popup: NSPopUpButton) {
        if let item = popup.itemArray.first(where: { ($0.representedObject as? String) == family }) {
            popup.select(item)
            return
        }
        let item = NSMenuItem(title: family, action: nil, keyEquivalent: "")
        item.representedObject = family
        popup.menu?.insertItem(item, at: 0)
        popup.select(item)
    }

    private func applyLocalizedStrings() {
        titleLabel.stringValue = L10n.tr("settings.typography.title", "Typography")
        fontSectionLabel.stringValue = L10n.tr("settings.typography.font.title", "Font")
        sizeSectionLabel.stringValue = L10n.tr("settings.typography.size.title", "Font Size")

        let previewTitle = L10n.tr("settings.typography.mode.preview", "Preview")
        let sourceTitle = L10n.tr("settings.typography.mode.source", "Source")
        let latinTitle = L10n.tr("settings.typography.script.latin", "English")
        let chineseTitle = L10n.tr("settings.typography.script.chinese", "Chinese")

        previewFontRowLabel.stringValue = previewTitle
        sourceFontRowLabel.stringValue = sourceTitle
        previewSizeRowLabel.stringValue = previewTitle
        sourceSizeRowLabel.stringValue = sourceTitle

        previewLatinFontLabel.stringValue = latinTitle
        sourceLatinFontLabel.stringValue = latinTitle
        previewLatinSizeLabel.stringValue = latinTitle
        sourceLatinSizeLabel.stringValue = latinTitle

        previewChineseFontLabel.stringValue = chineseTitle
        sourceChineseFontLabel.stringValue = chineseTitle
        previewChineseSizeLabel.stringValue = chineseTitle
        sourceChineseSizeLabel.stringValue = chineseTitle

        shortcutHintLabel.stringValue = L10n.tr(
            "settings.typography.size.shortcut_hint",
            "Use ⌘+ / ⌘- in the editor to adjust the active mode’s font size (%d–%d), and ⌘0 to reset.",
            Int(TypographyPreferences.minimumFontSize),
            Int(TypographyPreferences.maximumFontSize)
        )
        resetButton.title = L10n.tr("settings.typography.reset", "Reset to Defaults")
    }

    private func syncFromPreferences() {
        selectFont(preferences.previewLatinFont, in: previewLatinFontPopup)
        selectFont(preferences.previewChineseFont, in: previewChineseFontPopup)
        selectFont(preferences.sourceLatinFont, in: sourceLatinFontPopup)
        selectFont(preferences.sourceChineseFont, in: sourceChineseFontPopup)

        updateSizeDisplay(preferences.previewLatinFontSize, label: previewLatinSizeValue, stepper: previewLatinSizeStepper)
        updateSizeDisplay(preferences.previewChineseFontSize, label: previewChineseSizeValue, stepper: previewChineseSizeStepper)
        updateSizeDisplay(preferences.sourceLatinFontSize, label: sourceLatinSizeValue, stepper: sourceLatinSizeStepper)
        updateSizeDisplay(preferences.sourceChineseFontSize, label: sourceChineseSizeValue, stepper: sourceChineseSizeStepper)
    }

    private func updateSizeDisplay(_ size: Double, label: NSTextField, stepper: NSStepper) {
        let intSize = Int(size.rounded())
        label.stringValue = "\(intSize) pt"
        stepper.doubleValue = size
    }

    @objc private func previewLatinFontChanged(_ sender: NSPopUpButton) {
        if let family = sender.selectedItem?.representedObject as? String {
            preferences.previewLatinFont = family
        }
    }

    @objc private func previewChineseFontChanged(_ sender: NSPopUpButton) {
        if let family = sender.selectedItem?.representedObject as? String {
            preferences.previewChineseFont = family
        }
    }

    @objc private func sourceLatinFontChanged(_ sender: NSPopUpButton) {
        if let family = sender.selectedItem?.representedObject as? String {
            preferences.sourceLatinFont = family
        }
    }

    @objc private func sourceChineseFontChanged(_ sender: NSPopUpButton) {
        if let family = sender.selectedItem?.representedObject as? String {
            preferences.sourceChineseFont = family
        }
    }

    @objc private func previewLatinSizeChanged(_ sender: NSStepper) {
        preferences.previewLatinFontSize = sender.doubleValue
    }

    @objc private func previewChineseSizeChanged(_ sender: NSStepper) {
        preferences.previewChineseFontSize = sender.doubleValue
    }

    @objc private func sourceLatinSizeChanged(_ sender: NSStepper) {
        preferences.sourceLatinFontSize = sender.doubleValue
    }

    @objc private func sourceChineseSizeChanged(_ sender: NSStepper) {
        preferences.sourceChineseFontSize = sender.doubleValue
    }

    @objc private func resetDefaults(_ sender: Any?) {
        preferences.resetAll()
    }

    @objc private func preferencesDidChange(_ notification: Notification) {
        syncFromPreferences()
    }

    @objc private func languageDidChange(_ notification: Notification) {
        applyLocalizedStrings()
        syncFromPreferences()
    }
}
