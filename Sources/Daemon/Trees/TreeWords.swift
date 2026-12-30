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
        return """
            \(task.words)

            It is done when: \(task.done)
            \(answers.joined())
            \(part) Once it works, commit, push this branch and open a pull request, not a draft. Don't merge it: \
            the user does. End with two lines: what works now, and how you saw it. If you can't do it, say why and \
            open no pull request.
            """
    }
}
