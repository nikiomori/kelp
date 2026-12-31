import Core
import Foundation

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

    /// The pull requests the agent is asked to look at before they go in, or nil when there is no new one.
    func looks(since before: TaskTree) -> String? {
        let new = tasks.filter { task in
            guard task.state == .merging, let check = task.check, check.words == nil else { return false }
            return check.asked != before[task.id]?.check?.asked
        }
        guard !new.isEmpty else { return nil }
        return new.map { task in
            let name = "\(id.prefix(8)) \(task.id)", commit = task.check?.head.prefix(10) ?? ""
            let untested =
                task.check?.passed == 0
                ? "\nNo check ran on it on GitHub, so it is right only when its agent says how it tested this." : ""
            return """
                #\(task.number ?? 0) of “\(task.id)” can go in once you have looked at it. \
                `kelp tree review \(name)` prints what was asked for, the draft the user said OK to, and what it \
                changes. When all of that is there and nothing else is touched, say what you saw in a line for the \
                user, and Kelp merges it:\(untested)
                kelp tree judge \(name) \(commit) right "All 3 points of the draft are there"
                When something is missing or wrong, this goes to its agent, so tell it all it needs:
                kelp tree judge \(name) \(commit) wrong "…"
                """
        }.joined(separator: "\n\n")
    }

    /// What the agent is told when pull requests that passed alone failed `checks` together.
    static func failedTogether(_ line: [(tree: TaskTree, task: TreeTask)], _ checks: [String]) -> String {
        let all = line.map { tree, task in
            "#\(task.number ?? 0) (`\(tree.id.prefix(8)) \(task.id)` at \(task.check?.head.prefix(10) ?? ""))"
        }
        return """
            \(all.joined(separator: " and ")) each passed alone, but not together: \(checks.joined(separator: ", ")) \
            failed, so none of them went in. Look which one has to change (`kelp tree review <id> <task>`) and send \
            that one back: `kelp tree judge <id> <task> <commit> wrong "…"`, with what the others change, because \
            its agent doesn't know them. The others go in once you say `right` again.
            """
    }

    /// What a task's agent is told, with what the user said about the project. It knows nothing else. One on a server
    /// (`onHost`) can't open the draft's files, which are on this Mac.
    func prompt(for task: TreeTask, told: [String] = [], onHost: Bool = false) -> String {
        let answers = questions.filter { $0.holds.isEmpty || $0.holds.contains(task.id) }.compactMap { question in
            question.answer.map { "The user was asked “\(question.text)” and answered: \($0)\n" }
        }
        let others = tasks.count { $0.state != .dropped } > 1
        let part = """
            This is one part of what the user wrote. Other agents work on the other parts at the same time, in \
            folders of their own, so change only what this part needs.
            """
        let how = [
            "It is done when: \(task.done)", TreeTask.told(told) + answers.joined(),
            task.approved.map { task.built($0, onHost: onHost) } ?? task.changes, others ? part : nil,
            task.isDrawn ? TreeTask.draws : task.lands == .main ? TreeTask.goesIn : TreeTask.opens
        ]
        return TaskBrief(title: task.title, words: task.words, wrote: words).message(
            telling: how.compactMap { $0?.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
                .joined(separator: "\n\n"))
    }
}

extension TreeTask {
    static let opens = """
        Once it works, commit, push this branch and open the pull request as a draft. When people will see a \
        difference, show it there: a picture from before, one from after, and where something moves a short video, all \
        of the real thing with made-up names in it. Give the same files to Kelp:
        kelp tree prove --before before.png --after after.png --video share.mp4
        Then mark the pull request ready. Don't merge it: somebody looks at it first. \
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

    /// What its agent is told when the manager sent the work back.
    static func back(_ words: String) -> String {
        "Your pull request isn't right yet: \(words)\n\nPut that right and push it to the same branch. End with two "
            + "lines: what is different now, and how you saw it. If nothing has to change, say why and push nothing."
    }

    /// What the user said about the project, as a line for each.
    fileprivate static func told(_ lines: [String]) -> String {
        lines.isEmpty ? "" : "What the user wants of all work here:\n\(lines.joined(separator: "\n"))\n"
    }

    /// All the manager has to judge a pull request by, but for the change itself.
    func asked(_ view: GitHub.PRView, told: [String]) -> String {
        let ok = approved.map { built($0) }, said = (talk ?? []).filter { $0.who == .user }.map(\.words)
        return [
            "What was asked for: \(words)", "It is done when: \(done)", ok,
            told.isEmpty ? nil : Self.told(told).trimmingCharacters(in: .newlines),
            said.isEmpty ? nil : "What the user said of the drafts: \(said.joined(separator: " / "))",
            proof.map {
                "How it looks: \([$0.before, $0.after, $0.video].compactMap(\.self).joined(separator: ", "))"
            },
            "What its agent says of #\(view.pr.number), “\(view.pr.title)”:\n\(view.body)"
        ].compactMap(\.self).joined(separator: "\n\n")
    }

    /// What was to be different in the drafts so far, for an agent that begins in the middle.
    fileprivate var changes: String? {
        let said = (talk ?? []).map { $0.who == .user ? "“\($0.words)”" : $0.words }
        return said.isEmpty
            ? nil : "The user saw a draft already and wants it different: \(said.joined(separator: " "))"
    }

    /// What its agent is told when its draft is to change: what the user said since it was made, as they said it, and
    /// what the manager adds.
    func redraw(_ words: String) -> String {
        let said = (talk ?? []).filter { $0.who == .user && $0.draft == draft?.number }.map(\.words)
        let theirs = said.isEmpty ? "" : "The user said: \(said.joined(separator: "\n"))\n\n"
        return "Change the draft before anything is built. \(theirs)\(words)\n\nThen show it with `kelp tree draft` as "
            + "before, its first line saying what is different, and end your turn."
    }

    /// What its agent is told once the user said OK.
    func built(_ ok: TreeDraftOK, onHost: Bool = false) -> String {
        let shown = drafts?.first { $0.number == ok.draft }
        let picked = shown?.options.first { $0.name == ok.option } ?? shown?.views.first
        let files = [picked?.picture, shown?.page].compactMap(\.self)
        let look = files.isEmpty || onHost ? "" : " It is in \(files.joined(separator: " and "))."
        return "The user said OK to \(ok.asText).\(look) Build exactly that."
    }
}
