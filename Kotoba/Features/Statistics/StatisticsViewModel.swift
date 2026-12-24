//
//  StatisticsViewModel.swift
//  Kotoba
//

import Combine
import Foundation
import SwiftData

@MainActor
final class StatisticsViewModel: ObservableObject {
    @Published private(set) var statistics: StudyStatistics?
    @Published private(set) var selectedRange: StatisticsTimeRange = .sevenDays
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let service: StudyStatisticsService
    private let calculator: StudyStatisticsCalculator
    private var loadTask: Task<Void, Never>?
    private var cached: (input: StudyStatisticsInput, calendar: Calendar, now: Date)?

    init(
        service: StudyStatisticsService? = nil,
        calculator: StudyStatisticsCalculator? = nil
    ) {
        self.service = service ?? StudyStatisticsService()
        self.calculator = calculator ?? StudyStatisticsCalculator()
    }

    func load(context: ModelContext, calendar: Calendar, now: Date = Date()) {
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil

        cached = nil
        let container = context.container
        loadTask = Task { [weak self, service] in
            do {
                let input = try await service.makeInput(in: container)
                guard !Task.isCancelled, let self else { return }
                self.loadTask = nil
                self.cached = (input, calendar, now)
                self.calculateSelectedRange()
            } catch {
                guard !Task.isCancelled else { return }
                self?.statistics = nil
                self?.isLoading = false
                self?.errorMessage = "无法加载学习统计：\(error.localizedDescription)"
            }
        }
    }

    func selectRange(_ range: StatisticsTimeRange) {
        guard selectedRange != range else { return }
        selectedRange = range
        calculateSelectedRange()
    }

    private func calculateSelectedRange() {
        // While loading, the pending fetch will use the most recently selected range.
        guard let cached else { return }
        loadTask?.cancel()
        isLoading = true
        loadTask = Task { [weak self, calculator, selectedRange] in
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                calculator.calculate(
                    input: cached.input,
                    calendar: cached.calendar,
                    now: cached.now,
                    range: selectedRange
                )
            }.value
            guard !Task.isCancelled else { return }
            self?.statistics = result
            self?.isLoading = false
        }
    }
}
