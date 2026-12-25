//
//  HomeDashboardViewModel.swift
//  Kotoba
//
//  Created by Codex on 2026/6/17.
//

import Combine
import Foundation
import SwiftData

@MainActor
final class HomeDashboardViewModel: ObservableObject {
    @Published private(set) var snapshot = HomeDashboardSnapshot(
        wordBookID: nil,
        wordBookName: "",
        wordBookDescription: "",
        totalWordCount: 0,
        remainingNewWordCount: 0,
        dueReviewCount: 0,
        reviewingWordCount: 0,
        masteredWordCount: 0,
        reviewForecast: [],
        hasWordBooks: false,
        isBuiltInWordBook: false,
        example: nil
    )
    @Published private(set) var wordBooks: [WordBook] = []
    @Published private(set) var activity: DailyActivity?
    @Published private(set) var errorMessage: String?
    private(set) var asOf = Date()
    private(set) var refreshAt: Date?
    private var requestID = UUID()

    private let dashboardService: HomeDashboardService
    private let wordBookService: WordBookService

    init(
        dashboardService: HomeDashboardService? = nil,
        wordBookService: WordBookService? = nil
    ) {
        self.dashboardService = dashboardService ?? HomeDashboardService()
        self.wordBookService = wordBookService ?? WordBookService()
    }

    func plan(group: DailyPlanCalculator.GroupState, goal: Int?, newLimit: Int, reviewLimit: Int) -> DailyPlan? {
        guard let activity, errorMessage == nil else { return nil }
        return DailyPlanCalculator().calculate(
            hasBook: snapshot.hasWordBooks, group: group, activity: activity,
            available: snapshot.remainingNewWordCount, due: snapshot.dueReviewCount,
            nextStep: snapshot.nextStepToday, goal: goal, newLimit: newLimit, reviewLimit: reviewLimit
        )
    }

    func invalidate() {
        requestID = UUID()
        refreshAt = nil
        activity = nil
    }

    func load(
        context: ModelContext, selectedWordBookID: String,
        now: Date = Date(), calendar: Calendar = .current,
        updateSelectedWordBookID: (String) -> Void
    ) async {
        guard !Task.isCancelled else { return }
        let request = UUID()
        requestID = request
        if selectedWordBookID != snapshot.wordBookID?.uuidString { activity = nil }
        errorMessage = nil
        do {
            let result = try dashboardService.makeSnapshot(
                in: context, selectedIDString: selectedWordBookID, now: now, calendar: calendar
            )
            var counts = DailyActivity()
            if let id = result.snapshot.wordBookID {
                counts = try await DailyActivityService().load(
                    in: context.container, bookID: id, now: now, calendar: calendar
                )
            }
            guard !Task.isCancelled, requestID == request else { return }
            asOf = now
            refreshAt = result.snapshot.nextStepToday ?? calendar.dateInterval(of: .day, for: now)?.end
            wordBooks = result.wordBooks
            snapshot = result.snapshot
            activity = counts
            let resolvedID = result.snapshot.wordBookID?.uuidString ?? ""
            if resolvedID != selectedWordBookID { updateSelectedWordBookID(resolvedID) }
        } catch {
            guard !Task.isCancelled, requestID == request else { return }
            refreshAt = nil
            activity = nil
            errorMessage = "首页数据加载失败：\(error.localizedDescription)"
        }
    }

    func refreshExample(context: ModelContext) {
        guard let wordBookID = snapshot.wordBookID else {
            return
        }

        do {
            try PerformanceTrace.measure("Home random example load") {
                let books = try wordBookService.fetchWordBooks(in: context)
                guard let book = books.first(where: { $0.id == wordBookID }) else {
                    return
                }

                let candidates = book.words.filter { !$0.isArchived }
                let others = candidates.filter { $0.id != snapshot.example?.wordID }
                snapshot.example = dashboardService.randomExample(from: others)
                    ?? dashboardService.randomExample(from: candidates)
                errorMessage = nil
            }
        } catch {
            errorMessage = "随机例句加载失败：\(error.localizedDescription)"
        }
    }
}
