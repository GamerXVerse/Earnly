@testable import EarnlySystems
import XCTest
@testable import Earnly

@MainActor
final class NativeScreenTimeIntegrationTests: XCTestCase {
    func testFactoryRequiresExplicitDebugSimulation() {
        XCTAssertFalse(ScreenTimeServiceFactory.make(arguments: []).isSimulated)
        #if DEBUG
        XCTAssertTrue(ScreenTimeServiceFactory.make(arguments: ["-earnly-demo"]).isSimulated)
        #else
        XCTAssertFalse(ScreenTimeServiceFactory.make(arguments: ["-earnly-demo"]).isSimulated)
        #endif
    }

    func testAllowanceAppearsActiveOnlyForVerifiedRegistration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let system = try EarnlySystem(fileURL: directory.appendingPathComponent("state.json"), provenance: .observed)
        try await system.handle(.authorizationChanged(.approved))
        let cycle = try await system.configure(
            policy: .standard, selection: ActivitySelection(id: UUID(), applicationCount: 1, categoryCount: 0, webDomainCount: 0)
        )
        XCTAssertEqual(NativeScreenTimeService.stage(.available(cycle), monitoring: .registered(cycle)), .available)
        XCTAssertEqual(NativeScreenTimeService.stage(.available(cycle), monitoring: .interrupted), .failed(.monitoringInterrupted))
        XCTAssertEqual(NativeScreenTimeService.stage(.available(cycle), monitoring: .cleanupPending), .failed(.cleanupPending))
    }

    func testProductionDashboardAndCompletionFollowDurableRewardsAndVerifiedActivation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state.json")
        let system = try EarnlySystem(fileURL: file, provenance: .observed)
        try await system.handle(.authorizationChanged(.approved))
        let initial = try await system.configure(
            policy: .init(initialAllowance: .fifteen, requiredQuestions: 2, rewardedMinutes: 7),
            selection: .init(id: UUID(), applicationCount: 1, categoryCount: 0, webDomainCount: 0)
        )
        try await system.handle(.monitoringInstalled(cycleID: initial.id))
        try await system.handle(.accessReleased(cycleID: initial.id))

        func snapshot(_ system: EarnlySystem, monitoring: NativeMonitoringStatus) async -> ServiceSnapshot {
            await NativeScreenTimeService.makeSnapshot(
                from: .init(dashboard: system.dashboard(), monitoring: monitoring, rewardReleasePending: false),
                system: system
            )
        }

        func view(_ snapshot: ServiceSnapshot) -> DashboardViewState {
            DashboardViewStateAdapter.make(from: snapshot, capabilities: .init(proactivePractice: true))
        }

        var current = await snapshot(system, monitoring: .registered(initial))
        XCTAssertTrue(view(current).canStartPractice)
        XCTAssertEqual(view(current).activeAllowanceSeconds, 900)
        XCTAssertNil(view(current).remainingAllowanceSeconds)
        XCTAssertNil(view(current).accuracy)

        let session = try await system.startPractice()
        let question = try XCTUnwrap(session.questions.first)
        let wrong = try XCTUnwrap(question.options.first(where: { $0.id != question.correctAnswerID }))
        _ = try await system.submitAnswer(sessionID: session.id, questionID: question.id, answerID: wrong.id)
        current = await snapshot(system, monitoring: .registered(initial))
        XCTAssertTrue(view(current).canResumePractice)
        XCTAssertEqual(view(current).totalQuestionsAnswered, 1)
        XCTAssertEqual(view(current).accuracy, 0)
        XCTAssertEqual(view(current).bankedSeconds, 0)

        let last = try XCTUnwrap(session.questions.last)
        _ = try await system.submitAnswer(sessionID: session.id, questionID: last.id, answerID: last.correctAnswerID)
        _ = try await system.grantReward(for: session.id)
        _ = try await system.grantReward(for: session.id)
        current = await snapshot(system, monitoring: .registered(initial))
        XCTAssertEqual(view(current).bankedSeconds, 420)
        XCTAssertEqual(view(current).lifetimeEarnedSeconds, 420)
        XCTAssertEqual(view(current).studyStreakDays, 1)
        XCTAssertEqual(view(current).accuracy, 0.5)
        XCTAssertEqual(AppModel.nativeRewardOutcome(for: session.id, snapshot: current), .deposited(minutes: 7))

        try await system.handle(.thresholdReached(cycleID: initial.id))
        try await system.handle(.shieldApplied(cycleID: initial.id))
        current = await snapshot(system, monitoring: .shielded)
        XCTAssertEqual(view(current).remedialAction?.title, "Use banked time")
        try await system.reserveBankIfRestricted()
        let reserved = await system.currentCycle()
        let earned = try XCTUnwrap(reserved)
        current = await snapshot(system, monitoring: .pending)
        XCTAssertEqual(view(current).pendingActivationSeconds, 420)
        XCTAssertEqual(AppModel.nativeRewardOutcome(for: session.id, snapshot: current), .restoring(minutes: 7))

        try await system.handle(.operationFailed(cycleID: earned.id, .monitoring))
        current = await snapshot(system, monitoring: .interrupted)
        XCTAssertEqual(AppModel.nativeRewardOutcome(for: session.id, snapshot: current),
                       .setupFailed(minutes: 7, retryable: true))
        XCTAssertEqual(view(current).lifetimeEarnedSeconds, 420)

        try await system.retryPendingOperation()
        try await system.handle(.monitoringInstalled(cycleID: earned.id))
        try await system.handle(.accessReleased(cycleID: earned.id))
        let reopened = try EarnlySystem(fileURL: file, provenance: .observed)
        try await reopened.handle(.authorizationChanged(.approved))
        current = await snapshot(reopened, monitoring: .registered(earned))
        XCTAssertEqual(view(current).bankedSeconds, 0)
        XCTAssertEqual(view(current).lifetimeEarnedSeconds, 420)
        XCTAssertEqual(view(current).activeAllowanceSeconds, 420)
        XCTAssertEqual(AppModel.nativeRewardOutcome(for: session.id, snapshot: current), .released(minutes: 7))
    }

    func testFrontendExamChoicesMapToTheNativeCatalog() {
        let profile = PreviewStudyProfile(selectedExams: [.sat, .ap], selectedAPSubjects: [.calculusAB])
        XCTAssertEqual(NativeScreenTimeService.exams(from: profile), [.sat, .ap(subjectCode: "calculus-ab")])
        XCTAssertFalse(PreviewStudyProfile(selectedExams: [.ap]).hasConcreteExam)
        XCTAssertEqual(Set(PreviewAPSubject.available.map(\.systemCode)), Set(APSubject.allCases.map(\.rawValue)))
        for subject in PreviewAPSubject.available {
            let apOnly = PreviewStudyProfile()
            apOnly.toggle(subject)
            XCTAssertTrue(apOnly.hasConcreteExam)
            XCTAssertEqual(NativeScreenTimeService.exams(from: apOnly), [.ap(subjectCode: subject.systemCode)])
        }
        XCTAssertEqual(ServiceFailure.from(PracticeError.insufficientQuestions(required: 10, available: 2)),
                       .insufficientQuestions(required: 10, available: 2))
    }

    func testAPPracticePresentationPreservesCodeCalculatorAndSources() throws {
        let bank = try ExamBank.loadBundled()
        let java = try XCTUnwrap(bank.questions.first { $0.id == "ap-computer-science-a-receipt-quotient" })
        let javaView = NativeScreenTimeService.practiceQuestion(java)
        XCTAssertTrue(javaView.isCodePassage)
        XCTAssertEqual(javaView.passage, java.passage)
        let history = try XCTUnwrap(bank.questions.first { $0.exam == .ap(subjectCode: "us-history") })
        XCTAssertFalse(NativeScreenTimeService.practiceQuestion(history).sources.isEmpty)
        let calculus = try XCTUnwrap(bank.questions.first { $0.exam == .ap(subjectCode: "calculus-ab") })
        XCTAssertNotNil(NativeScreenTimeService.practiceQuestion(calculus).calculator)
    }

    func testInterruptedMonitoringOffersRetryEvenWithPendingReward() {
        var snapshot = ServiceSnapshot.fresh(provenance: .observed)
        snapshot.authorization = .approved
        snapshot.stage = .failed(.monitoringInterrupted)
        snapshot.pendingReward = PendingReward(sessionID: UUID(), minutes: 10, releaseFailed: false)
        let presentation = DashboardPresentation.make(from: snapshot)
        XCTAssertEqual(presentation.state, .monitoringFailed)
        XCTAssertEqual(presentation.primary?.action, .retryOperation)
    }
}
