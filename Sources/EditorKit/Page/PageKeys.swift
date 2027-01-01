import AppKit

/// What a page's text has beside Apple's own attributes. Not an extension of `NSAttributedString.Key`: that would
/// compile every file with an attribute in it again after any change to EditorKit.
enum PageKey {
    /// How far a row's words stand over the bottom of their line, for the text to be in its middle.
    static let pageLift = NSAttributedString.Key("kelpPageLift")
    /// How wide a line of written Markdown is unwrapped, with the room its paragraph has around it.
    static let writtenWidth = NSAttributedString.Key("kelpWrittenWidth")
    /// Code in a line: how far its ground goes past it.
    static let codeGround = NSAttributedString.Key("kelpCodeGround")
}
