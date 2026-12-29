import Foundation

/// Reports store fixed category codes. Translate them only for display, so
/// saved history stays readable in any language.
enum ReportLabel {
    static func text(_ group: String, _ code: String) -> String {
        Bundle.main.localizedString(forKey:"report.\(group).\(code)",value:code,table:nil)
    }
}

extension GlideReport.End { var label: String { ReportLabel.text("end",rawValue) } }
extension GlideReport.Kind { var label: String { ReportLabel.text("kind",rawValue) } }
extension GlideReport.Result { var label: String { ReportLabel.text("result",rawValue) } }
extension GlideReport.Scroll { var label: String { ReportLabel.text("scroll",rawValue) } }
extension GlideReport.Notice { var label: String { ReportLabel.text("notice",rawValue) } }
