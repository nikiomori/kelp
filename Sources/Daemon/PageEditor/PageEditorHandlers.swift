import Core

extension PageEditorCheck: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Result { try await editor.check() }
}
extension PageEditorGet: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.get()
        return Done()
    }
}
extension PageEditorRemove: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.remove()
        return Done()
    }
}
extension PageEditorOpen: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Result { try await editor.open(self) }
}
extension PageEditorLook: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.look(view, dark: dark)
        return Done()
    }
}
extension PageEditorAnswer: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.answer(folder, text)
        return Done()
    }
}
extension PageEditorClose: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        editor.close(view)
        return Done()
    }
}
extension PageEditorChanges: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Result { try await editor.changes(folder) }
}
extension PageEditorSent: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.sent(folder, changes, comments)
        return Done()
    }
}
extension PageEditorShowNewer: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.showNewer(folder)
        return Done()
    }
}

extension Methods {
    static let pageEditorMethods: [any Answered.Type] = [
        PageEditorCheck.self, PageEditorGet.self, PageEditorRemove.self, PageEditorOpen.self, PageEditorLook.self,
        PageEditorAnswer.self, PageEditorClose.self, PageEditorChanges.self, PageEditorSent.self,
        PageEditorShowNewer.self
    ]
}
