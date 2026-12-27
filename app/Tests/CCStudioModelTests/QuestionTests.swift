import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// What waits for the person includes the questions of the sessions they started (CC-67,
/// criterion 1): pow/cc-app with an access request, a hand-in and three sessions that wait, the
/// person's that asks a question, the app's that asks for a permission and a Lead's; beside them
/// a session that waits on a board this Mac has not paired, and one in no board's checkout. The
/// menu's row, the Island's and the room's count the first two only, and the room and the Island
/// list them, each opening its session's place. Nothing answers.
@MainActor
@Suite struct QuestionTests {
    let context = IslandFixtures.context
    let ccApp = QuestionFixtures.ccApp
    let nb = StudioPresenter.noBreak

    func room(_ state: StudioState) throws -> Room {
        try #require(StudioPresenter.screen(state, appearance: .system, context: context).room)
    }

    // MARK: - What a question is

    @Test func aQuestionIsAWaitingSessionThePersonOrTheAppStartedOnABoardThisMacHasPaired() {
        let state = QuestionFixtures.oneBoard()
        // The app's session, then the person's, as the core lists them, the newest state first.
        #expect(state.questions(on: ccApp).map(\.id) == [QuestionFixtures.permission.id, QuestionFixtures.question.id])
        // Not the Lead's session, which waits too.
        #expect(QuestionFixtures.leads.state == .waiting && QuestionFixtures.leads.board == ccApp.description)
        #expect(!QuestionPresenter.isQuestion(QuestionFixtures.leads))
        // Not the one on a board this Mac has not paired, nor the one in no board's checkout.
        #expect(state.questions(on: QuestionFixtures.unpaired).isEmpty)
        #expect(QuestionFixtures.nowhere.board == nil)
        #expect(!state.boards.contains(QuestionFixtures.unpaired))
        // Nor a session at work, nor one that is done: only a wait.
        for other in SessionsView.State.allCases where other != .waiting {
            var session = QuestionFixtures.question
            session.state = other
            #expect(!QuestionPresenter.isQuestion(session), "\(other)")
        }

        // None while the core is not running, nor once the board's key stopped working.
        var stopped = state
        stopped.coreChanged(.stopped)
        #expect(stopped.questions(on: ccApp).isEmpty)
        var refused = state
        var notPaired = QuestionFixtures.ccAppView()
        notPaired.status = .notPaired
        refused.receive(notPaired)
        #expect(refused.questions(on: ccApp).isEmpty)
    }

    // MARK: - The counts

    @Test func aBoardsWaitingAddsItsQuestionsToItsRequestsAndHandInsInTheMenuTheIslandAndTheRoom() throws {
        let state = QuestionFixtures.oneBoard()
        // One access request, one task In Review and two questions wait; two tasks are In Progress.
        let menu = MenuPresenter.screen(state, keyed: state.boards, context: context)
        let section = try #require(menu.sections.first { $0.board == ccApp })
        #expect(section.header.text == "pow/cc-app · 4 waiting · 2 working")
        #expect(section.header.voiceOver == "pow/cc-app, 4 waiting, 2 working")
        #expect(section.parts == "1 request · 1 in review · 2 questions · 2 working")

        // The Island: the board's row, and the collapsed count, which adds every board's.
        let island = IslandPresenter.screen(state, context: context)
        let part = try #require(island.boards.first { $0.board == ccApp })
        #expect(part.header.detail == "4 waiting · 2 working")
        #expect(part.header.voiceOver == section.header.voiceOver)
        #expect(part.waiting == 4)
        #expect(island.collapsed.count == "4 waiting")
        #expect(island.collapsed.voiceOver == "CC, 4 waiting")

        // The room's Waiting list, and the sidebar's row, which counts as the room does.
        let screen = StudioPresenter.screen(state, appearance: .system, context: context)
        let waiting = try #require(screen.room?.waiting)
        #expect(waiting.title == "Waiting" && waiting.count == "4")
        #expect(waiting.empty == nil)
        #expect(screen.boards.first { $0.board == ccApp }?.waiting == "4 waiting")

        // With two boards, the collapsed Island adds pow/commitcycle's four.
        let two = IslandPresenter.screen(QuestionFixtures.twoBoards(), context: context)
        #expect(two.collapsed.count == "8 waiting")

        // One question is 'question'.
        var one = state
        var view = QuestionFixtures.view
        view.sessions.rows.removeAll { $0.id == QuestionFixtures.permission.id }
        one.receiveSessions(view)
        let single = try #require(MenuPresenter.screen(one, keyed: one.boards, context: context).sections.first)
        #expect(single.parts == "1 request · 1 in review · 1 question · 2 working")
        #expect(IslandPresenter.screen(one, context: context).collapsed.count == "3 waiting")

        // The core stopped: the questions count for nothing, what the board's view holds still does.
        var stopped = state
        stopped.coreChanged(.stopped)
        let menuStopped = try #require(MenuPresenter.screen(stopped, keyed: stopped.boards, context: context).sections.first)
        #expect(menuStopped.parts == "1 request · 1 in review · 2 working")
        #expect(IslandPresenter.screen(stopped, context: context).collapsed.count == "2 waiting")
    }

    @Test func aBoardWithNothingElseWaitingCountsItsQuestionsAndItsListIsNotEmpty() throws {
        var view = QuestionFixtures.ccAppView()
        view.requests = BoardView.Rows(rows: [])
        view.inReview = BoardView.Rows(rows: [])
        view.counts?.inReview = 0
        var state = StudioFixtures.read([view], showing: ccApp)
        state.receiveSessions(QuestionFixtures.view)
        let waiting = try #require(try room(state).waiting)
        #expect(waiting.count == "2")
        #expect(waiting.empty == nil)
        #expect(waiting.requests == nil && waiting.review.isEmpty)
        #expect(waiting.questions.count == 2)
        #expect(IslandPresenter.screen(state, context: context).collapsed.count == "2 waiting")
        #expect(MenuPresenter.screen(state, keyed: state.boards, context: context).sections.first?.parts == "2 questions · 2 working")
    }

    // MARK: - The lists

    @Test func theRoomListsEachQuestionAfterTheRequestsWithWhoWhatSinceWhenAndAnswerInItsTerminal() throws {
        let waiting = try #require(try room(QuestionFixtures.oneBoard()).waiting)
        // The requests' row, the questions, the newest first, then the tasks In Review.
        #expect(waiting.requests?.place == .requests(ccApp))
        #expect(waiting.questions.map(\.id) == [QuestionFixtures.permission.id, QuestionFixtures.question.id])
        #expect(waiting.review.map(\.place) == [.task(ccApp, "CC-5")])

        let permission = try #require(waiting.questions.first)
        // A name from Claude Code's list.
        #expect(permission.text == "Codex sessions asks for a permission")
        #expect(permission.detail == "40\(nb)s ago")
        #expect(permission.answer == "Answer in its terminal")
        #expect(permission.voiceOver == "Codex sessions asks for a permission, 40\(nb)s ago. Answer in its terminal")
        #expect(permission.place == .session(ccApp, "CC-65"))

        let question = try #require(waiting.questions.last)
        // No name: its task's session.
        #expect(question.text == "CC-61's session asks a question")
        #expect(question.detail == "3\(nb)min ago")
        #expect(question.voiceOver == "CC-61's session asks a question, 3\(nb)min ago. Answer in its terminal")
        #expect(question.place == .session(ccApp, "CC-61"))
        #expect(question.task == "CC-61")

        // Once, under the questions: the session holds them, and the board records none.
        #expect(waiting.questionsNote == "In the session only. Not on the board's record.")
        // A row holds its words, its place and its session's task, which a world shows it by, and
        // nothing else: nothing in it answers or decides.
        #expect(
            Mirror(reflecting: question).children.map(\.label) == ["id", "text", "detail", "answer", "voiceOver", "place", "task"])

        // A list with no question says nothing of them.
        let quiet = try #require(try room(StudioFixtures.read([QuestionFixtures.ccAppView()], showing: ccApp)).waiting)
        #expect(quiet.questions.isEmpty && quiet.questionsNote == nil)
        #expect(quiet.count == "2")
    }

    @Test func backGivesFocusBackToTheFirstQuestionThatOpensTheSessionsPlace() throws {
        var view = QuestionFixtures.view
        var second = QuestionFixtures.question
        second.id = "e2d4f6a8-0b1c-4d3e-9f5a-7b6c8d9e0f1a"
        view.sessions.rows.append(second)
        var state = QuestionFixtures.oneBoard()
        state.receiveSessions(view)
        let room = try room(state)
        // Two sessions on CC-61 open its place: Back gives focus to the first, by its session's id.
        #expect(room.waiting?.questions.filter { $0.place == .session(ccApp, "CC-61") }.count == 2)
        #expect(room.question(returningTo: .session(ccApp, "CC-61"))?.id == QuestionFixtures.question.id)
        #expect(room.question(returningTo: .session(ccApp, "CC-65"))?.id == QuestionFixtures.permission.id)
        // Not the board's agent sessions, which the room's own row opens, nor any other place.
        #expect(room.question(returningTo: .sessions(ccApp)) == nil)
        #expect(room.question(returningTo: .task(ccApp, "CC-61")) == nil)
        #expect(room.question(returningTo: .session(ccApp, "CC-1")) == nil)
        #expect(room.question(returningTo: nil) == nil)
    }

    @Test func whatEachQuestionWaitsForAndWhoAsks() {
        var session = QuestionFixtures.question
        let words: [(SessionsView.Wait?, String)] = [
            (.question, "CC-61's session asks a question"), (.permission, "CC-61's session asks for a permission"),
            (.plan, "CC-61's session has a plan for you to approve"), (.form, "CC-61's session asks you to fill in a form"),
            (nil, "CC-61's session waits for you"),
        ]
        for (wait, text) in words {
            session.waitingFor = wait
            #expect(QuestionPresenter.text(session) == text, "\(String(describing: wait))")
        }
        // Who: the session's name, else its task's session, else its folder's name.
        session.name = "Studio pages"
        #expect(QuestionPresenter.who(session) == "Studio pages")
        session.name = ""
        #expect(QuestionPresenter.who(session) == "CC-61's session")
        session.task = nil
        #expect(QuestionPresenter.who(session) == "cc-61")
        // A session with no task has no place of its own: it opens the board's agent sessions.
        #expect(QuestionPresenter.place(session, board: ccApp) == .sessions(ccApp))
        session.task = "CC-61"
        #expect(QuestionPresenter.place(session, board: ccApp) == .session(ccApp, "CC-61"))
    }

    @Test func theIslandListsEachQuestionInTheBoardsPartNewestFirstWithTheRoomsWords() throws {
        let state = QuestionFixtures.oneBoard()
        let island = IslandPresenter.screen(state, context: context)
        let part = try #require(island.boards.first { $0.board == ccApp })
        // The questions came 40 s and 3 min ago, the request 30 min ago, the hand-in 3 h ago.
        #expect(part.latest.map(\.kind) == [.question, .question, .request, .handIn])
        #expect(part.latest.map(\.key.id) == [QuestionFixtures.permission.id, QuestionFixtures.question.id, "REQ-12", "CC-5"])
        let rows = try room(state).waiting?.questions ?? []
        for (row, question) in zip(part.latest.prefix(2), rows) {
            #expect(row.title == question.text)
            #expect(row.detail == question.detail)
            #expect(row.voiceOver == question.voiceOver)
            #expect(row.place == question.place)
            #expect(row.note == "Answer in its terminal")
        }
        #expect(part.latest.map(\.place) == [.session(ccApp, "CC-65"), .session(ccApp, "CC-61"), .requests(ccApp), .task(ccApp, "CC-5")])
        // Only a question has a line under its words.
        #expect(part.latest.suffix(2).allSatisfy { $0.note == nil })
        // Up and Down move through them, after the board's row; Return opens the place.
        #expect(island.rows.map(\.kind) == [.board, .question, .question, .request, .handIn])
        // A row opens a page in the app: nothing in the Island answers or decides.
        #expect(island.rows.allSatisfy { $0.place.isInApp })

        // The menu counts the questions and lists none: its rows are the board's.
        let menu = MenuPresenter.screen(state, keyed: state.boards, context: context)
        let without = MenuPresenter.screen(
            StudioFixtures.read([QuestionFixtures.ccAppView()], showing: ccApp), keyed: [ccApp], context: context)
        #expect(menu.sections.first?.rows == without.sections.first?.rows)
    }

    @Test func aRowWithNoTimeGoesAfterTheRowsWithOne() throws {
        var view = QuestionFixtures.view
        var undated = QuestionFixtures.question
        undated.since = "not a time"
        view.sessions.rows = [undated, QuestionFixtures.permission]
        var state = StudioFixtures.read([QuestionFixtures.ccAppView()], showing: ccApp)
        state.receiveSessions(view)
        let part = try #require(IslandPresenter.screen(state, context: context).boards.first)
        #expect(part.latest.map(\.key.id) == [QuestionFixtures.permission.id, "REQ-12", "CC-5", undated.id])
        // The room keeps the core's order.
        let rows = try room(state).waiting?.questions ?? []
        #expect(rows.map(\.id) == [undated.id, QuestionFixtures.permission.id])
        #expect(rows.first?.detail == nil)
        #expect(rows.first?.voiceOver == "CC-61's session asks a question. Answer in its terminal")
    }

    // MARK: - The poll while the window is closed

    @Test func theAppAsksForTheSessionsWhileTheWindowIsClosedOnlyWhileTheIslandShowsOrQuestionsNotify() {
        let commitcycle = QuestionFixtures.commitcycle
        let on = NotificationSettings()
        let offForOne = NotificationSettings(off: [ccApp: [.questions]])
        let offForBoth = NotificationSettings(off: [ccApp: [.questions], commitcycle: [.questions]])
        // The Island shows: whatever the settings say.
        #expect(QuestionsPoll.whileClosed(paired: [ccApp], islandShown: true, settings: offForOne))
        // Questions notify for a board paired.
        #expect(QuestionsPoll.whileClosed(paired: [ccApp], islandShown: false, settings: on))
        #expect(QuestionsPoll.whileClosed(paired: [ccApp, commitcycle], islandShown: false, settings: offForOne))
        // Otherwise not at all: Questions off for every board paired, and the Island not shown.
        #expect(!QuestionsPoll.whileClosed(paired: [ccApp], islandShown: false, settings: offForOne))
        #expect(!QuestionsPoll.whileClosed(paired: [ccApp, commitcycle], islandShown: false, settings: offForBoth))
        // Nor while no board is paired: no session can be a question.
        #expect(!QuestionsPoll.whileClosed(paired: [], islandShown: true, settings: on))
        // Other kinds off change nothing.
        let othersOff = NotificationSettings(off: [ccApp: Set(NotificationKind.allCases).subtracting([.questions])])
        #expect(QuestionsPoll.whileClosed(paired: [ccApp], islandShown: false, settings: othersOff))
    }
}
