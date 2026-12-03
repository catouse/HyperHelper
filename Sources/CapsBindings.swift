import Carbon.HIToolbox

enum CapsAction: String, Codable, CaseIterable {
    case left, right, up, down, home, end, pageUp, pageDown
    case escape, returnKey, tab, space, delete, forwardDelete, f13, block

    private var key: (title: String, code: Int?) {
        switch self {
        case .left:          ("← 向左", kVK_LeftArrow)
        case .right:         ("→ 向右", kVK_RightArrow)
        case .up:            ("↑ 向上", kVK_UpArrow)
        case .down:          ("↓ 向下", kVK_DownArrow)
        case .home:          ("Home", kVK_Home)
        case .end:           ("End", kVK_End)
        case .pageUp:        ("Page Up", kVK_PageUp)
        case .pageDown:      ("Page Down", kVK_PageDown)
        case .escape:        ("Esc", kVK_Escape)
        case .returnKey:     ("回车", kVK_Return)
        case .tab:           ("Tab", kVK_Tab)
        case .space:         ("空格", kVK_Space)
        case .delete:        ("向后删除", kVK_Delete)
        case .forwardDelete: ("向前删除", kVK_ForwardDelete)
        case .f13:           ("F13", kVK_F13)
        case .block:         ("屏蔽按键", nil)
        }
    }

    var title: String { L10n.text(key.title) }
    var keyCode: UInt16? { key.code.map(UInt16.init) }
}

struct CapsBinding: Codable, Equatable {
    var source: UInt16
    var action: CapsAction
    var enabled = true

    static func presets(disabledRules: Set<String> = []) -> [Self] {
        [Self(source: UInt16(kVK_ANSI_Comma), action: .f13, enabled: !disabledRules.contains("comma")),
         Self(source: UInt16(kVK_ANSI_Period), action: .block, enabled: !disabledRules.contains("period"))]
    }

    // Rules follow the physical ANSI positions, independently of the current input source.
    static let sourceKeys: [(code: UInt16, title: String)] = {
        let letters: [(Int, String)] = [
            (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"),
            (kVK_ANSI_E, "E"), (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"),
            (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"), (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"),
            (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"), (kVK_ANSI_P, "P"),
            (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
            (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"),
            (kVK_ANSI_Y, "Y"), (kVK_ANSI_Z, "Z")
        ]
        let numbers: [(Int, String)] = [
            (kVK_ANSI_0, "0"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"),
            (kVK_ANSI_4, "4"), (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"),
            (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9")
        ]
        let punctuation: [(Int, String)] = [
            (kVK_ANSI_Comma, ","), (kVK_ANSI_Period, "."), (kVK_ANSI_Slash, "/"),
            (kVK_ANSI_Semicolon, ";"), (kVK_ANSI_Quote, "'"), (kVK_ANSI_LeftBracket, "["),
            (kVK_ANSI_RightBracket, "]"), (kVK_ANSI_Backslash, "\\"), (kVK_ANSI_Minus, "-"),
            (kVK_ANSI_Equal, "="), (kVK_ANSI_Grave, "`")
        ]
        return (letters + numbers + punctuation).map { (UInt16($0.0), $0.1) }
    }()

    static func validated(_ bindings: [Self]) -> [Self] {
        let supported = Set(sourceKeys.map(\.code))
        var seen: Set<UInt16> = []
        return bindings.filter { supported.contains($0.source) && seen.insert($0.source).inserted }
    }
}

enum CapsTrialPartner {
    case j, space

    var code: UInt16 { self == .j ? UInt16(kVK_ANSI_J) : UInt16(kVK_Space) }
    var title: String { self == .j ? "J" : L10n.text("空格") }

    static func preferred(for bindings: [CapsBinding]) -> Self {
        bindings.contains { $0.source == Self.j.code && $0.enabled } ? .space : .j
    }
}
