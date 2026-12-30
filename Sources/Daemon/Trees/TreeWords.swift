import Core

// What kelpd tells the agents of a goal, in words.

extension TaskTree {
    /// What the agent is woken for, or nil when nothing takes judgement.
    func news(since before: TaskTree) -> String? {
        if state == .done, before.state != .done {
            return
                "Every task is merged. Look at the whole, then `kelp tree tell` the user in two lines what they have."
        }
        let stuck = tasks.filter { $0.state == .stuck && before[$0.id]?.state != .stuck }
        guard !stuck.isEmpty else { return nil }
        return stuck.map { "“\($0.id)” is stuck: \($0.note ?? "")" }.joined(separator: "\n")
    }

    /// What a task's agent is told. It knows nothing else.
    func prompt(for task: TreeTask) -> String {
        let answers = questions.filter { $0.holds.isEmpty || $0.holds.contains(task.id) }.compactMap { question in
            question.answer.map { "The user was asked “\(question.text)” and answered: \($0)\n" }
        }
        let others = tasks.count { $0.state != .dropped } > 1
        let part =
            others
            ? """
            This is one part of: \(words)
            Other agents work on the other parts at the same time, in folders of their own, so change only what this \
            part needs.
            """ : "The user wrote: \(words)"
        let approved = task.approved.map { "\n\(task.built($0))\n" } ?? task.changes.map { "\n\($0)\n" } ?? ""
        return """
            \(task.words)

            It is done when: \(task.done)
            \(answers.joined())\(approved)
            \(part) \(task.isDrawn ? TreeTask.draws : task.lands == .main ? TreeTask.goesIn : TreeTask.opens)
            """
    }
}

extension TreeTask {
    static let opens = """
        Once it works, commit, push this branch and open a pull request, not a draft. Don't merge it: the user does. \
        End with two lines: what works now, and how you saw it. If you can't do it, say why and open no pull request.
        """
    static let goesIn = """
        This one is small and goes straight to main, so open no pull request. Once it works, commit it, and then run
        kelp tree main "<the command that tests what you changed>"
        It takes in what main got since, runs your command in this folder and pushes what passed: give it the time \
        the tests need. When it stops, put right what it says and run it again. Where the project has no tests for \
        this, or main can't be pushed to, push your branch and open a pull request instead, not a draft. End with two \
        lines: what works now, and how you saw it. If you can't do it, say why and leave main as it is.
        """
    static let draws = """
        The user looks at a draft first, so change no code yet. Draw what people will see, in two or three ways that \
        really differ, or in one where there is only one: each a picture, for example of a small HTML page you made. \
        Keep these files out of the project, in $TMPDIR. Then show it, the way you would take first:
        kelp tree draft "Where does Share go?" --option "At the top: people look there first" --picture top.png \
        --option "In the menu: keeps the page quiet" --picture menu.png --part "Also as a picture" \
        --part-off "Copy the times as text" --page share.html
        The question is a line. A picture of the same way in another case is `--view "With a long name" --picture \
        long.png`, after the options, and where there is nothing to choose one `--picture` alone will do. `--part` \
        is something the user can switch off and `--part-off` something they can add, whichever way they pick. \
        `--page` is one file with the whole of it. Leave out what you don't need, and end your turn there: you are \
        told what they say.
        """

    /// What was to be different in the drafts so far, for an agent that begins in the middle.
    fileprivate var changes: String? {
        let said = (talk ?? []).filter { $0.who == .manager }.map(\.words)
        return said.isEmpty
            ? nil : "The user saw a draft already and wants it different: \(said.joined(separator: " "))"
    }

    /// What its agent is told once the user said OK.
    func built(_ ok: TreeDraftOK) -> String {
        let shown = drafts?.first { $0.number == ok.draft }
        let picked = shown?.options.first { $0.name == ok.option } ?? shown?.views.first
        let files = [picked?.picture, shown?.page].compactMap(\.self)
        let look = files.isEmpty ? "" : " It is in \(files.joined(separator: " and "))."
        return "The user said OK to \(ok.asText).\(look) Build exactly that."
    }
}
