import Foundation
import Testing

@testable import Stride

/// How a column's cards group under their goals (W3033): each goal heads its
/// tasks at the place of its first task, and a task with no goal, or whose
/// goal the pages did not name, stays alone in its place.
struct BoardColumnSectionsTests {
    private typealias ID = BoardColumnSections.Section.ID

    @Test("puts a goal's tasks under one goal header at its first task's place")
    func groupsAtFirstTask() throws {
        let cards = [
            try BoardFixtures.card(1, "W1", goal: nil),
            try BoardFixtures.card(2, "W2", goal: 4790),
            try BoardFixtures.card(3, "W3", goal: nil),
            try BoardFixtures.card(4, "W4", goal: 4790),
        ]

        let sections = BoardColumnSections(cards: cards, goals: [BoardFixtures.goal()]).sections

        #expect(sections.map(\.id) == [ID.task(1), .goal(4790), .task(3)])
        let group = try #require(sections.dropFirst().first)
        #expect(group.goal == BoardFixtures.goal())
        #expect(group.tasks.map(\.identifier) == ["W2", "W4"])
        #expect(group.indentsTasks)
    }

    @Test("keeps tasks with no goal in their place")
    func looseTasksStay() throws {
        let cards = [
            try BoardFixtures.card(1, "W1", goal: nil),
            try BoardFixtures.card(2, "W2", goal: nil),
        ]

        let sections = BoardColumnSections(cards: cards, goals: [BoardFixtures.goal()]).sections

        #expect(sections.map(\.id) == [ID.task(1), .task(2)])
        #expect(sections.allSatisfy { $0.goal == nil && $0.indentsTasks == false && $0.tasks.count == 1 })
    }

    @Test("merges a second page's tasks into the existing goal group")
    func secondPageJoinsGroup() throws {
        let firstPage = [
            try BoardFixtures.card(1, "W1", goal: 4790),
            try BoardFixtures.card(2, "W2", goal: nil),
        ]
        let secondPage = [
            try BoardFixtures.card(3, "W3", goal: nil),
            try BoardFixtures.card(4, "W4", goal: 4790),
        ]
        // Each page names the goals of its own cards, so G88 comes twice, the
        // later page's counts last.
        let goals = [BoardFixtures.goal(done: 2), BoardFixtures.goal(done: 3)]

        let sections = BoardColumnSections(cards: firstPage + secondPage, goals: goals).sections

        #expect(sections.map(\.id) == [ID.goal(4790), .task(2), .task(3)])
        let group = try #require(sections.first)
        #expect(group.tasks.map(\.identifier) == ["W1", "W4"])
        #expect(group.goal?.done == 3)
    }

    @Test("shows a task whose goal is missing from goals as a loose task")
    func missingGoalIsLoose() throws {
        // G89 was archived, or is on no page the column brought.
        let cards = [
            try BoardFixtures.card(1, "W1", goal: 4791),
            try BoardFixtures.card(2, "W2", goal: 4790),
            try BoardFixtures.card(3, "W3", goal: 4791),
        ]

        let sections = BoardColumnSections(cards: cards, goals: [BoardFixtures.goal()]).sections

        #expect(sections.map(\.id) == [ID.task(1), .goal(4790), .task(3)])
        #expect(sections.first?.goal == nil)
        #expect(sections.last?.goal == nil)
    }

    @Test("with no cards is empty, whatever goals the page named")
    func noCards() {
        #expect(BoardColumnSections(cards: [], goals: [BoardFixtures.goal()]).sections.isEmpty)
        #expect(BoardColumnSections(cards: [], goals: []).sections.isEmpty)
    }

    @Test("two goals each head their own tasks in the order their first tasks come")
    func twoGoals() throws {
        let cards = [
            try BoardFixtures.card(1, "W1", goal: 4791),
            try BoardFixtures.card(2, "W2", goal: 4790),
            try BoardFixtures.card(3, "W3", goal: 4791),
        ]
        let goals = [BoardFixtures.goal(), BoardFixtures.goal(4791, "G89", done: 0, total: 2)]

        let sections = BoardColumnSections(cards: cards, goals: goals).sections

        #expect(sections.map(\.id) == [ID.goal(4791), .goal(4790)])
        #expect(sections.map { $0.tasks.map(\.identifier) } == [["W1", "W3"], ["W2"]])
    }

    @Test("lays the sections out as one list, each goal's tasks set in under its card")
    func rowsSetTasksIn() throws {
        let cards = [
            try BoardFixtures.card(1, "W1", goal: nil),
            try BoardFixtures.card(2, "W2", goal: 4790),
            try BoardFixtures.card(3, "W3", goal: 4790),
        ]

        let rows = BoardColumnSections(cards: cards, goals: [BoardFixtures.goal()]).rows

        #expect(rows.map(\.id) == [ID.task(1), .goal(4790), .task(2), .task(3)])
        #expect(rows.map(\.indent) == [0, 0, BoardColumnSections.Row.goalTaskIndent, BoardColumnSections.Row.goalTaskIndent])
        #expect(BoardColumnSections.Row.goalTaskIndent == 16)
        #expect(rows.map { $0.card?.identifier } == ["W1", nil, "W2", "W3"])
    }

    @Test("names the goals it shows in the column's order, and each goal's cards (W3034)")
    func goalIDsAndTaskIDs() throws {
        let cards = [
            try BoardFixtures.card(1, "W1", goal: 4791),
            try BoardFixtures.card(2, "W2", goal: 4790),
            try BoardFixtures.card(3, "W3", goal: nil),
            try BoardFixtures.card(4, "W4", goal: 4791),
            // G90 is on no page the column brought, so W5 is alone.
            try BoardFixtures.card(5, "W5", goal: 4792),
        ]
        let goals = [BoardFixtures.goal(), BoardFixtures.goal(4791, "G89", done: 0, total: 2)]

        let sections = BoardColumnSections(cards: cards, goals: goals)

        #expect(sections.goalIDs == [4791, 4790])
        #expect(sections.taskIDs(of: 4791) == [1, 4])
        #expect(sections.taskIDs(of: 4790) == [2])
        #expect(sections.taskIDs(of: 4792).isEmpty)
    }

    @Test("names no goal when no card of a named goal is shown")
    func goalWithNoCard() throws {
        let sections = BoardColumnSections(cards: [try BoardFixtures.card(1, "W1", goal: nil)], goals: [BoardFixtures.goal()])

        #expect(sections.goalIDs.isEmpty)
        #expect(sections.taskIDs(of: 4790).isEmpty)
    }

    // MARK: What the goal card shows and reads

    @Test(
        "Goal card label reads the identifier, title and done of total, in English and in German",
        arguments: [
            ("en", "Goal G88, Ship the Stride app, 2 of 7 done"),
            ("de", "Ziel G88, Ship the Stride app, 2 von 7 erledigt"),
        ]
    )
    func reading(localeIdentifier: String, expected: String) {
        let goal = BoardFixtures.goal()
        let locale = Locale(identifier: localeIdentifier)

        #expect(goal.fraction(in: locale) == "2/7")
        #expect(goal.reading(in: locale) == expected)
    }
}
