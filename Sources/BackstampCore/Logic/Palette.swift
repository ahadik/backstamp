import Foundation

/// Hex color constants matching the CSS palette (five ramps × seven shades; see
/// product-specs/colors.md). Views turn these into dynamic colors.
public enum Palette {
    public static let brandPrimary = ["#ACEE68", "#8CC354", "#6E9A41", "#51732E", "#364E1D", "#1D2C0D", "#0B1304"]
    public static let brandSecondary = ["#DDF3E8", "#A8CEBC", "#87A697", "#677F74", "#495B52", "#2D3933", "#131A16"]
    public static let info = ["#ECF1FA", "#C2D4F1", "#85AEE5", "#5589C4", "#3D6491", "#274261", "#122235"]
    public static let surfaceCanvas = ["#D9D9B5", "#B1B193", "#8B8B73", "#676754", "#454538", "#25251D", "#11110C"]
    public static let surfaceNeutral = ["#EBEFED", "#C1C7C5", "#9BA09E", "#777B79", "#545756", "#343636", "#171818"]
    public static let white = "#FFFFFF"
    public static let success = "#00B56E"
    public static let failure = "#FF4D32"
    public static let warning = "#FF9F0A"

    /// Shade 1–7 of a ramp.
    public static func shade(_ ramp: [String], _ n: Int) -> String { ramp[n - 1] }
}
