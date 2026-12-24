import AppKit
import EditorKit

/// The words of a Markdown page written on inside another built-in's page (a task's): Files shows them, saves them as
/// they're typed and takes in what agents write meanwhile (`Contributions.pageField`).
@MainActor
package protocol PageField: AnyObject {
    var view: NSView { get }
    /// What its page asks of the text itself: its steps, its placeholder, files dropped on it.
    var editor: CodeEditor { get }
    /// The page's file; nil until there are words for one.
    var path: String? { get }
    /// Words typed a moment ago aren't in the file yet.
    var isEdited: Bool { get }
    /// How high it is at a width.
    func height(at width: CGFloat) -> CGFloat
    /// The file was made some other way (files were kept with the task).
    func made(_ path: String)
    /// The line of the file that a line of the text is, both from 1.
    func fileLine(_ line: Int) -> Int
    /// Writes what was typed a moment ago. False: it isn't in the file, and why was said.
    @discardableResult func save() async -> Bool
    /// The same before the field goes. False: the person stays to see to it.
    func close() async -> Bool
    /// Don't Save: nothing writes the words any more.
    func discard()
}

/// What a field is of.
package struct PageFieldPlace {
    /// The page's file, or nil when there's none yet.
    package var path: String?
    /// The folder its links are relative to until then.
    package var folder: String
    /// Makes the file once there are words for it. Nil: it couldn't, and why was said.
    package var make: @MainActor () async -> String?
    /// Keeps a picture with the page at a path, and returns where, as the page writes it.
    package var keep: @MainActor (_ picture: String, _ page: String) async -> String?
    package init(
        path: String?, folder: String, make: @escaping @MainActor () async -> String?,
        keep: @escaping @MainActor (_ picture: String, _ page: String) async -> String?
    ) {
        (self.path, self.folder, self.make, self.keep) = (path, folder, make, keep)
    }
}
