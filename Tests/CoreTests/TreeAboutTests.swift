import Core
import Testing

/// What a message to the manager is about comes apart from the user's words again, whatever stands in them.
@Test(
    arguments: [
        (.goal(project: "tide", after: nil), "The best tide chart is a dial"),
        (.goal(project: "harbour.api, new", after: "0a1b2c3d"), "Two\n\nparagraphs"), (.tree, "And the wind"),
        (.draft(2, task: "share"), "Beside the name"), (.answer("Dark blue or black?", holds: []), "Black"),
        (.answer("Which one?\n\nThe picture has two.", holds: ["dial", "night"]), "The first\n\none")
    ] as [(TreeAbout, String)])
func aMessageToTheManagerComesApart(about: TreeAbout, words: String) throws {
    let read = try #require(TreeAbout.read(words + "\n\n" + about.line("9f8e7d6c-1111-2222")))
    #expect(read.words == words && read.about == about && read.tree == "9f8e7d6c")
}

@Test(arguments: ["Fix the typo", "Two\n\nparagraphs", "This is about the task tree 9f8e7d6c."])
func otherWordsAreAboutNoTree(message: String) { #expect(TreeAbout.read(message) == nil) }

@Test(
    arguments: [
        (
            TaskTold.backStart + "the dial is too small.\n\nSee it at 44 points." + TaskTold.backEnd
                + " to the branch.",
            .back("the dial is too small.\n\nSee it at 44 points.")
        ), (TaskTold.redrawStart + "Larger", .draft), (TaskTold.okStart + "2 of “share”", .draft),
        (TaskTold.followStart + "CI check \"test\" failed", .followed), ("Make it larger", nil)
    ] as [(String, TaskTold?)])
func whatATasksAgentIsToldIsKnown(message: String, told: TaskTold?) { #expect(TaskTold(message) == told) }
