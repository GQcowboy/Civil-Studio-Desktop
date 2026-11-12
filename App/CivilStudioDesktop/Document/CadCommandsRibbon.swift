import Foundation

/// CUI: the Customize Ribbon sheet (tabs, panels and buttons of the ribbon).
final class CustomizeRibbonCommand: CadCommand {
    static let names = ["CUI", "RIBBONCUSTOMIZE", "CUSTOMIZERIBBON"]
    static let title = "Customize Ribbon"
    static let help = "Chooses the ribbon's tabs, panels and buttons: rename, reorder, move, hide, add any command, remove duplicates, reset"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.customizeRibbon); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}
