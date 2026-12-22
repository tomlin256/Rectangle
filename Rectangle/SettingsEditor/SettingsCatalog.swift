/// SettingsCatalog.swift

import Foundation

/// One setting the settings editor lists: the `Default` that holds it, how its value reads as text,
/// and its default.
struct SettingEntry {
    let setting: Default
    let value: SettingValue
    /// Rectangle reads the setting only at launch, so a change takes effect after a restart.
    let needsRestart: Bool
    /// Posted after a change, beside `.configImported`.
    let extraNotification: Notification.Name?

    var key: String { setting.key }
    var kind: SettingKind { value.kind }
    var defaultValue: CodableDefault { value.defaultValue }

    private init(_ setting: Default, _ kind: SettingKind, _ defaultValue: CodableDefault,
                 restart: Bool, extraNotification: Notification.Name? = nil) {
        self.setting = setting
        self.value = SettingValue(kind: kind, defaultValue: defaultValue)
        self.needsRestart = restart
        self.extraNotification = extraNotification
    }

    // Each helper's default argument is the default its class gives when `Defaults.swift` names none.

    static func bool(_ setting: BoolDefault, _ defaultValue: Bool = false, restart: Bool = false) -> SettingEntry {
        SettingEntry(setting, .bool, CodableDefault(bool: defaultValue), restart: restart)
    }

    static func optionalBool(_ setting: OptionalBoolDefault, restart: Bool = false) -> SettingEntry {
        SettingEntry(setting, .optionalBool, CodableDefault(int: 0), restart: restart)
    }

    static func int(_ setting: IntDefault, _ defaultValue: Int = 0, restart: Bool = false) -> SettingEntry {
        SettingEntry(setting, .int, CodableDefault(int: defaultValue), restart: restart)
    }

    static func positiveInt(_ setting: PositiveIntDefault, _ defaultValue: Int, restart: Bool = false) -> SettingEntry {
        SettingEntry(setting, .positiveInt, CodableDefault(int: defaultValue), restart: restart)
    }

    static func float(_ setting: FloatDefault, _ defaultValue: Float = 0, restart: Bool = false) -> SettingEntry {
        SettingEntry(setting, .float, CodableDefault(float: defaultValue), restart: restart)
    }

    static func double(_ setting: DoubleDefault, _ defaultValue: Double = 0, restart: Bool = false) -> SettingEntry {
        SettingEntry(setting, .double, CodableDefault(double: defaultValue), restart: restart)
    }

    static func string(_ setting: StringDefault, restart: Bool = false) -> SettingEntry {
        SettingEntry(setting, .string, CodableDefault(string: nil), restart: restart)
    }

    static func json<T: Codable>(_ setting: JSONDefault<T>, _ defaultValue: T? = nil, restart: Bool = false,
                                 extraNotification: Notification.Name? = nil) -> SettingEntry {
        let accepts: (String) -> Bool = { text in
            (try? JSONDecoder().decode(T.self, from: Data(text.utf8))) != nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = defaultValue.flatMap { try? encoder.encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        return SettingEntry(setting, .json(accepts: accepts), CodableDefault(string: encoded),
                            restart: restart, extraNotification: extraNotification)
    }

    static func intEnum<E: RawRepresentable>(_ setting: IntEnumDefault<E>, _ defaultValue: E,
                                             restart: Bool = false) -> SettingEntry where E.RawValue == Int {
        SettingEntry(setting, enumKind(E.self), CodableDefault(int: defaultValue.rawValue), restart: restart)
    }

    /// Unset and unknown raw values read as `.resize`, raw 0.
    static func subsequentExecution(_ setting: SubsequentExecutionDefault) -> SettingEntry {
        SettingEntry(setting, enumKind(SubsequentExecutionMode.self), CodableDefault(int: 0), restart: false)
    }

    /// A bit set of `CycleSize` raw values; unset reads as 0, the empty set.
    static func cycleSizes(_ setting: CycleSizesDefault) -> SettingEntry {
        SettingEntry(setting, .int, CodableDefault(int: 0), restart: false)
    }

    /// Unset reads as `.standard`, raw 0, but lets the first blur enable choose Glass.
    static func blurMaterial(_ setting: BlurMaterialPreference) -> SettingEntry {
        SettingEntry(setting, enumKind(BlurMaterial.self), CodableDefault(int: 0), restart: false)
    }

    private static func enumKind<E: RawRepresentable>(_ type: E.Type) -> SettingKind where E.RawValue == Int {
        .intEnum(caseName: { raw in E(rawValue: raw).map { String(describing: $0) } })
    }
}

/// Every setting in `Defaults`, in the order `Defaults.swift` declares them, written in the form
/// `.kind(Defaults.name[, default][, labelled arguments])`, one per line.
/// `SettingsEditorTests` parses this file and `Defaults.swift` and fails when they disagree.
enum SettingsCatalog {
    static let entries: [SettingEntry] = [
        .bool(Defaults.launchOnLogin),
        .json(Defaults.disabledApps),
        .bool(Defaults.hideMenuBarIcon),
        .bool(Defaults.alternateDefaultShortcuts),
        .subsequentExecution(Defaults.subsequentExecutionMode),
        .positiveInt(Defaults.tileColumnsMaxWindows, 3),
        .positiveInt(Defaults.tileRowsMaxWindows, 3),
        .cycleSizes(Defaults.selectedCycleSizes),
        .bool(Defaults.cycleSizesIsChanged),
        .intEnum(Defaults.cornerCycleExpansionAxis, .horizontal),
        .optionalBool(Defaults.layoutHelper),
        .bool(Defaults.layoutHelperKeyboard),
        .bool(Defaults.layoutHelperUrl),
        .bool(Defaults.layoutHelperCloseButton, true),
        .bool(Defaults.layoutHelperDenseGrids),
        .bool(Defaults.cooperativeCornerResize),
        .bool(Defaults.fitBesideSnappedWindows),
        .bool(Defaults.experimentalWindowAnimations),
        .optionalBool(Defaults.showMinimumWindowSizeWarning),
        .bool(Defaults.allowAnyShortcut),
        .optionalBool(Defaults.windowSnapping),
        .float(Defaults.almostMaximizeHeight),
        .float(Defaults.almostMaximizeWidth),
        .float(Defaults.gapSize),
        .bool(Defaults.skipGapTopEdge),
        .double(Defaults.snapBeforeReachingEdges),
        .float(Defaults.snapEdgeMarginTop, 5, restart: true),
        .float(Defaults.snapEdgeMarginBottom, 5, restart: true),
        .float(Defaults.snapEdgeMarginLeft, 5, restart: true),
        .float(Defaults.snapEdgeMarginRight, 5, restart: true),
        .optionalBool(Defaults.centeredDirectionalMove),
        .bool(Defaults.resizeOnDirectionalMove),
        .bool(Defaults.halvesPreserveOtherAxisSize),
        .bool(Defaults.repeatedMaximizeRestoresPrevious),
        .intEnum(Defaults.moveFixedSizeToEdge, .edgesAndCorners),
        .int(Defaults.ignoredSnapAreas, restart: true),
        .optionalBool(Defaults.traverseSingleScreen),
        .optionalBool(Defaults.thirdsAndFourthsAcrossDisplays),
        .optionalBool(Defaults.verticalSixthsCycleTwelfths),
        .bool(Defaults.useCursorScreenDetection),
        .double(Defaults.minimumWindowWidth, 0.25),
        .double(Defaults.minimumWindowHeight, 0.25),
        .float(Defaults.sizeOffset),
        .float(Defaults.widthStepSize, 30),
        .optionalBool(Defaults.unsnapRestore),
        .optionalBool(Defaults.unsnapRestoreFromSizeChange),
        .optionalBool(Defaults.curtainChangeSize, restart: true),
        .bool(Defaults.smallerShrinksMaximizedHeight, restart: true),
        .bool(Defaults.relaunchOpensMenu),
        .optionalBool(Defaults.obtainWindowOnClick),
        .float(Defaults.screenEdgeGapTop, 0),
        .float(Defaults.screenEdgeGapBottom, 0),
        .float(Defaults.screenEdgeGapLeft, 0),
        .float(Defaults.screenEdgeGapRight, 0),
        .bool(Defaults.screenEdgeGapsOnMainScreenOnly),
        .double(Defaults.screenEdgeGapTopNotch, -1),
        .optionalBool(Defaults.ignoreMenuBar),
        .string(Defaults.lastVersion, restart: true),
        .string(Defaults.installVersion, restart: true),
        .optionalBool(Defaults.showAllActionsInMenu),
        .optionalBool(Defaults.showAdditionalSizesInMenu),
        .double(Defaults.footprintAlpha),
        .double(Defaults.footprintBorderWidth, 2),
        .optionalBool(Defaults.footprintFade),
        .json(Defaults.footprintColor),
        .bool(Defaults.footprintBlur),
        .blurMaterial(Defaults.blurMaterial),
        .intEnum(Defaults.blurAppearance, .system),
        .bool(Defaults.SUEnableAutomaticChecks),
        .optionalBool(Defaults.todo),
        .bool(Defaults.todoMode),
        .string(Defaults.todoApplication),
        .float(Defaults.todoSidebarWidth, 400),
        .intEnum(Defaults.todoSidebarWidthUnit, .pixels),
        .intEnum(Defaults.todoSidebarSide, .right),
        .int(Defaults.snapModifiers),
        .string(Defaults.snapMode),
        .json(Defaults.snapZoneLayouts, extraNotification: .snapZoneLayoutsChanged),
        .int(Defaults.snapZoneModifiers, 131072),
        .intEnum(Defaults.snapZoneKeyAction, .snap),
        .bool(Defaults.snapPeek, true),
        .int(Defaults.snapPeekModifiers, 786432),
        .float(Defaults.snapPeekHoldDelay, 0.3),
        .intEnum(Defaults.autoRectangle, .learnOnly),
        .string(Defaults.autoRectangleLearningModel),
        .int(Defaults.autoRectangleLogCapacity, 5000),
        .float(Defaults.autoRectangleProbability, 0.7),
        .float(Defaults.autoRectangleEvidence, 5),
        .int(Defaults.autoRectangleAskModifiers, 1835008),
        .bool(Defaults.assistantControl),
        .bool(Defaults.assistantWindowTitles),
        .optionalBool(Defaults.attemptMatchOnNextPrevDisplay),
        .optionalBool(Defaults.centerAcrossDisplays),
        .optionalBool(Defaults.altThirdCycle),
        .optionalBool(Defaults.centerHalfCycles),
        .optionalBool(Defaults.cyclingOverlapOffset),
        .float(Defaults.cyclingOverlapOffsetSize, 11),
        .int(Defaults.cyclingOverlapMaxCascade, 1),
        .optionalBool(Defaults.stackBadge),
        .optionalBool(Defaults.stackSameSizeOnly),
        .json(Defaults.fullIgnoreBundleIds, restart: true),
        .bool(Defaults.notifiedOfProblemApps),
        .float(Defaults.specifiedHeight, 1050),
        .float(Defaults.specifiedWidth, 1680),
        .float(Defaults.horizontalSplitRatio, 50),
        .float(Defaults.verticalSplitRatio, 50),
        .optionalBool(Defaults.moveCursorAcrossDisplays),
        .optionalBool(Defaults.moveCursor),
        .optionalBool(Defaults.autoMaximize),
        .optionalBool(Defaults.applyGapsToMaximize),
        .optionalBool(Defaults.applyGapsToMaximizeHeight),
        .float(Defaults.cornerSnapAreaSize, 20),
        .bool(Defaults.cornerSnapAreaBelowMenuBar, true),
        .float(Defaults.shortEdgeSnapAreaSize, 145),
        .float(Defaults.cascadeAllDeltaSize, 30),
        .optionalBool(Defaults.sixthsSnapArea),
        .float(Defaults.stageSize, 190),
        .optionalBool(Defaults.dragFromStage),
        .optionalBool(Defaults.alwaysAccountForStage),
        .bool(Defaults.reserveStageSpaceWhenEmpty),
        .json(Defaults.landscapeSnapAreas, extraNotification: .defaultSnapAreas),
        .json(Defaults.portraitSnapAreas, extraNotification: .defaultSnapAreas),
        .optionalBool(Defaults.missionControlDragging),
        .intEnum(Defaults.enhancedUI, .automatic),
        .float(Defaults.footprintAnimationDurationMultiplier, 0),
        .optionalBool(Defaults.hapticFeedbackOnSnap),
        .float(Defaults.missionControlDraggingAllowedOffscreenDistance, 25),
        .int(Defaults.missionControlDraggingDisallowedDuration, 250),
        .int(Defaults.doubleClickTitleBar),
        .optionalBool(Defaults.doubleClickTitleBarRestore),
        .json(Defaults.doubleClickTitleBarIgnoredApps),
        .json(Defaults.doubleClickToolBarIgnoredApps, ["epp.package.java"]),
        .optionalBool(Defaults.ignoreDragSnapToo),
        .optionalBool(Defaults.systemWideMouseDown),
        .json(Defaults.systemWideMouseDownApps, Set<String>(["org.languagetool.desktop", "com.microsoft.teams2"])),
        .json(Defaults.directAnimationNativeResizeApps, Set<String>(["com.colliderli.iina"])),
        .bool(Defaults.internalTilingNotified),
        .intEnum(Defaults.screensOrderedByX, .yThenMinX),
        .optionalBool(Defaults.combinedDisplayMode),
        .bool(Defaults.greenButtonOverride),
        .bool(Defaults.mouseButtonShortcutsUseWindowUnderCursor),
        .bool(Defaults.ignoreShortcutsInMissionControl, true),
        .string(Defaults.newWindowAction),
        .bool(Defaults.wasWelcomeDisplayed),
        .bool(Defaults.stackAllSkipConfirmation),
    ]
}
