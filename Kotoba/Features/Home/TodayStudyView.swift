//
//  TodayStudyView.swift
//  Kotoba
//
//  Created by Codex on 2026/6/16.
//

import Combine
import SwiftData
import SwiftUI

struct TodayStudyView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.studySessions) private var sessions
    @Environment(\.automaticBackups) private var automaticBackups
    @AppStorage(AppSettings.dailyGoalEnabledKey) private var dailyGoalEnabled = true
    @AppStorage(AppSettings.dailyNewWordGoalKey) private var dailyNewWordGoal = AppSettings.defaultDailyNewWordGoal
    @AppStorage(AppSettings.studyGroupNewWordCountKey) private var studyGroupNewWordCount = AppSettings.defaultStudyGroupNewWordCount
    @AppStorage(AppSettings.reviewGroupWordCountKey) private var reviewGroupWordCount = AppSettings.defaultReviewGroupWordCount
    @AppStorage(AppSettings.selectedWordBookIDKey) private var selectedWordBookID = ""
    @StateObject private var viewModel = HomeDashboardViewModel()
    @State private var activeSession: StudySessionViewModel?
    @State private var studyPrompt: StudyPrompt?
    @State private var showsStudyPrompt = false
    @State private var studyError: String?
    @State private var isWordBookPickerPresented = false
    @State private var refreshID = 0
    @State private var showingSummary = false
    @State private var showingCount = false
    @State private var selectedCount = 1
    @State private var confirmedChoice: (book: UUID, count: Int)?
    @State private var showingMistakes = false
    @State private var searchText = ""
    @State private var searchSuggestions: [HomeSearchSuggestion] = []
    @State private var highlightedSuggestionID: UUID?
    @State private var selectedSearchWord: VocabularyWord?
    @State private var searchErrorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool
    private let searchService = HomeSearchService()
    let onOpenWordBookManagement: () -> Void

    init(onOpenWordBookManagement: @escaping () -> Void = {}) {
        self.onOpenWordBookManagement = onOpenWordBookManagement
    }

    private var content: some View {
        VStack(spacing: 0) {
            if let activeSession {
                PageScaffold(title: "今日学习", subtitle: "选择当前词书，开始新词学习或到期复习。") {
                    studySessionView(for: activeSession)
                }
            } else {
                dashboard
            }
        }
        .navigationTitle("今日学习")
        .onAppear { sessions?.refresh(in: modelContext) }
        .onDisappear {
            activeSession?.pause()
            activeSession = nil
            searchTask?.cancel()
        }
        .onChange(of: sessions?.owner) {
            if sessions?.owner == nil, activeSession == nil {
                viewModel.invalidate()
                reloadDashboard()
            }
        }
        .onChange(of: automaticBackups?.isReady) {
            if automaticBackups?.isReady == true, activeSession == nil {
                sessions?.refresh(in: modelContext)
                reloadDashboard()
            }
        }
        .onChange(of: automaticBackups?.restoreVersion) { reloadDashboard() }
        .onChange(of: selectedWordBookID) {
            if viewModel.activity == nil || selectedWordBookID != (viewModel.snapshot.wordBookID?.uuidString ?? "") {
                showingSummary = false
                showingCount = false
                showingMistakes = false
                reloadDashboard()
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active, activeSession == nil {
                sessions?.refresh(in: modelContext)
                reloadDashboard()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: modelContext)) { _ in
            if sessions?.owner == nil, sessions?.isImporting != true { reloadDashboard() }
        }
        .sheet(isPresented: $showingSummary) {
            if let plan {
                DailySummarySheet(plan: plan, bookName: viewModel.snapshot.wordBookName)
            }
        }
        .sheet(isPresented: $showingCount, onDismiss: startConfirmedChoice) {
            if let plan {
                DailyCountSheet(maximum: max(1, plan.maximumChoice), extra: plan.goal != nil, count: $selectedCount) {
                    if let id = viewModel.snapshot.wordBookID { confirmedChoice = (id, selectedCount) }
                    showingCount = false
                }
            }
        }
        .sheet(isPresented: $isWordBookPickerPresented) {
            WordBookPickerSheet(
                wordBooks: viewModel.wordBooks,
                selectedWordBookID: $selectedWordBookID,
                onManage: {
                    isWordBookPickerPresented = false
                    onOpenWordBookManagement()
                }
            )
        }
        .sheet(
            isPresented: Binding(
                get: { selectedSearchWord != nil },
                set: { isPresented in
                    if !isPresented {
                        selectedSearchWord = nil
                    }
                }
            )
        ) {
            if let selectedSearchWord {
                HomeSearchWordDetailView(
                    word: selectedSearchWord,
                    onSwitchWordBook: { wordBookID in
                        selectedWordBookID = wordBookID.uuidString
                    }
                )
            }
        }
        .alert(
            "搜索失败",
            isPresented: Binding(
                get: { searchErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        searchErrorMessage = nil
                    }
                }
            )
        ) {
            Button("好") {
                searchErrorMessage = nil
            }
        } message: {
            Text(searchErrorMessage ?? "")
        }
    }

    var body: some View {
        content
            .alert("无法继续学习", isPresented: Binding<Bool>(
                get: { studyError != nil }, set: { if !$0 { studyError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(studyError ?? "")
            }
            .alert(studyPrompt?.title ?? "", isPresented: $showsStudyPrompt, presenting: studyPrompt) { prompt in
                Button("取消", role: .cancel) {}
                if prompt.canResume {
                    Button(prompt.conflicts.isEmpty ? "继续原组" : "跳过受影响的词并继续") {
                        resume(prompt)
                    }
                }
                if !prompt.resumeOnly {
                    Button(prompt.newMode == nil ? "结束本组" : "结束原组并新开", role: .destructive) {
                        discard(prompt)
                    }
                }
            } message: { prompt in
                Text(prompt.message)
            }
    }

    private func studySessionView(for model: StudySessionViewModel) -> some View {
        let learning = model.mode == .newWordsOnly
        return StudyView(
            viewModel: model,
            completedTitle: learning ? "本词书暂无新词" : "当前暂无待复习单词",
            completedMessage: learning ? "这个词书中的新词已经全部学完。" : "当前词书没有已经到期的复习词。",
            onReturnHome: returnHome
        )
        .toolbar {
            ToolbarItem {
                Button(action: returnHome) {
                    Label("返回首页", systemImage: "chevron.left")
                }
                .help("返回首页，未完成的学习组会暂停")
            }
        }
        .onExitCommand(perform: returnHome)
    }

    private func returnHome() {
        activeSession?.pause()
        viewModel.invalidate()
        activeSession = nil
    }

    private var plan: DailyPlan? {
        viewModel.plan(
            group: sessions?.homeGroupState ?? .none,
            goal: dailyGoalEnabled ? dailyNewWordGoal : nil,
            newLimit: studyGroupNewWordCount, reviewLimit: reviewGroupWordCount
        )
    }

    private var allowsShortcuts: Bool {
        !isSearchFocused && !showsStudyPrompt && !isWordBookPickerPresented
            && selectedSearchWord == nil && studyError == nil && searchErrorMessage == nil
            && !showingSummary && !showingCount && !showingMistakes && activeSession == nil
    }

    private func performPrimary() {
        guard let plan, activeSession == nil else { return }
        closeSearchFromOutside()
        switch plan.recommendation {
        case .selectBook: onOpenWordBookManagement()
        case .checkGroup:
            guard let sessions else { return }
            if sessions.writeError != nil { sessions.retryWrite(in: modelContext) }
            else if sessions.readError != nil { sessions.refresh(in: modelContext) }
            else {
                let canContinue = !sessions.missingBook && sessions.conflicts.count < (sessions.checkpoint?.words.count ?? 0)
                requestStudy(resumeOnly: canContinue)
            }
        case .resume: requestStudy(resumeOnly: true)
        case .review: requestStudy(.dueReviewsOnly)
        case .learn, .chooseCount: chooseNewWords()
        case .later, .completed: showingSummary = true
        case .empty: isWordBookPickerPresented = true
        }
    }

    private func chooseNewWords() {
        guard let plan, plan.available > 0, activeSession == nil else { return }
        if plan.choosesCount {
            closeSearchFromOutside()
            selectedCount = min(plan.maximumChoice, AppSettings.clampedStudyGroupNewWordCount(studyGroupNewWordCount))
            confirmedChoice = nil
            showingCount = true
        } else {
            requestStudy(.newWordsOnly)
        }
    }

    private func startConfirmedChoice() {
        defer { confirmedChoice = nil }
        guard let choice = confirmedChoice, choice.book == viewModel.snapshot.wordBookID,
              plan?.choosesCount == true else { return }
        requestStudy(.newWordsOnly, chosenCount: choice.count)
    }

    private func requestStudy(
        _ mode: StudySession.Mode? = nil, resumeOnly: Bool = false, chosenCount: Int? = nil
    ) {
        guard let sessions, activeSession == nil, sessions.owner == nil, !sessions.isImporting else { return }
        closeSearchFromOutside()
        sessions.refresh(in: modelContext)
        if sessions.hasGroup {
            let prompt = StudyPrompt(
                sessions: sessions, currentBook: viewModel.snapshot.wordBookID, newMode: mode,
                resumeOnly: resumeOnly, chosenCount: chosenCount
            )
            if resumeOnly, prompt.canResume, prompt.conflicts.isEmpty, !prompt.switchesBook {
                resume(prompt)
            } else {
                studyPrompt = prompt
                showsStudyPrompt = true
            }
        } else if let mode, !sessions.isBlocked {
            start(mode, sessions: sessions, chosenCount: chosenCount)
        }
    }

    private func start(_ mode: StudySession.Mode, sessions: StudySessionCoordinator, chosenCount: Int?) {
        guard let bookID = viewModel.snapshot.wordBookID, selectedWordBookID == bookID.uuidString,
              let plan else { return }
        let count = plan.newCount(choice: chosenCount)
        // StudyQueueService clamps a zero input to one. Never send an exhausted quota.
        guard mode == .newWordsOnly ? count > 0 : plan.reviewGroup > 0 else { return }
        let model = StudySessionViewModel(coordinator: sessions)
        model.loadSession(
            context: modelContext, wordBookID: bookID, mode: mode,
            studyGroupNewWordCount: count, reviewGroupWordCount: plan.reviewGroup
        )
        activeSession = model
    }

    private func resume(_ prompt: StudyPrompt) {
        guard let sessions, let id = prompt.id else { return }
        let model = StudySessionViewModel(coordinator: sessions)
        do {
            try model.resume(id: id, context: modelContext, skipping: prompt.conflicts)
            if let book = prompt.bookID { selectedWordBookID = book.uuidString }
            activeSession = model
        } catch {
            studyError = error.localizedDescription
        }
    }

    private func discard(_ prompt: StudyPrompt) {
        guard let sessions else { return }
        do {
            guard prompt.id == sessions.checkpoint?.id, prompt.sequence == sessions.checkpoint?.sequence,
                  prompt.currentBook == viewModel.snapshot.wordBookID else { throw StudyCheckpointError.changed }
            try sessions.discard(in: modelContext)
            if let mode = prompt.newMode { start(mode, sessions: sessions, chosenCount: prompt.chosenCount) }
        } catch {
            studyError = error.localizedDescription
        }
    }

    private var dashboard: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 620
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 18 : 24) {
                    if let error = viewModel.errorMessage {
                        ContentUnavailableView {
                            Label("首页加载失败", systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("重试", action: reloadDashboard)
                        }
                    } else if sessions?.isImporting == true {
                        ProgressView("正在恢复备份…")
                    } else if let plan {
                        if let bookID = viewModel.snapshot.wordBookID {
                            searchSection(compact: compact)
                            header(plan, compact: compact)
                            DailyPlanRows(plan: plan, allowsShortcuts: allowsShortcuts,
                                          review: { requestStudy(.dueReviewsOnly) }, learn: chooseNewWords)
                                .disabled(sessions?.owner != nil || sessions?.writeError != nil || sessions?.readError != nil)
                            MistakePracticeSection(bookID: bookID, bookName: viewModel.snapshot.wordBookName,
                                                   showingList: $showingMistakes)
                                .id(bookID)
                            Divider()
                            supportingSections(compact: compact)
                            bookOverview
                            if viewModel.snapshot.isBuiltInWordBook { builtInAttribution }
                        } else {
                            header(plan, compact: compact)
                        }
                    } else {
                        ProgressView("正在加载今日计划…")
                    }
                }
                .padding(compact ? 18 : 28)
                .frame(maxWidth: 1040, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background { Color.clear.contentShape(Rectangle()).onTapGesture { closeSearchFromOutside() } }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
        .task(id: refreshID) {
            await viewModel.load(context: modelContext, selectedWordBookID: selectedWordBookID) {
                selectedWordBookID = $0
            }
            if !Task.isCancelled, isSearchFocused { scheduleSearchRefresh() }
        }
        .task(id: viewModel.asOf) {
            guard let deadline = viewModel.refreshAt else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                try Task.checkCancellation()
                reloadDashboard()
            } catch { return }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reloadDashboard() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reloadDashboard() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in reloadDashboard() }
    }

    private func header(_ plan: DailyPlan, compact: Bool) -> some View {
        DailyPlanHeader(plan: plan, bookID: viewModel.snapshot.wordBookID, date: viewModel.asOf,
                        compact: compact, allowsShortcuts: allowsShortcuts,
                        primary: performPrimary, discard: { requestStudy() })
    }

    private func supportingSections(compact: Bool) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
        return layout {
            randomExampleSection.frame(maxWidth: .infinity, alignment: .leading)
            reviewForecastSection.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var bookOverview: some View {
        let book = viewModel.snapshot
        return HStack {
            Text("词书概览　\(book.totalWordCount) 词 · 复习中 \(book.reviewingWordCount) · 已熟练 \(book.masteredWordCount)")
                .foregroundStyle(.secondary)
            Spacer()
            Button("词书管理", action: onOpenWordBookManagement).buttonStyle(.link)
        }
        .font(.callout)
    }

    private var builtInAttribution: some View {
        let attribution = AppAttribution.builtInVocabulary
        return HStack(spacing: 8) {
            Text("JLPT 内置词书数据来源：\(attribution.shortName)")
            Link("查看来源与许可", destination: attribution.url)
                .accessibilityLabel("查看 JLPT 内置词书数据来源与许可")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .contain)
    }

    private var bookPicker: some View {
        Button {
            closeSearchFromOutside()
            isWordBookPickerPresented = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "book.closed").foregroundStyle(.tint)
                Text(viewModel.snapshot.wordBookName).lineLimit(1).fontWeight(.medium)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
            }
        }
        .controlSize(.large)
        .help("切换词书")
        .accessibilityLabel("切换词书，当前为\(viewModel.snapshot.wordBookName)")
    }

    private var randomExampleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("今日一句")
                    .font(.headline)

                Spacer()

                Button {
                    viewModel.refreshExample(context: modelContext)
                } label: {
                    Label("换一句", systemImage: "shuffle")
                }
                .buttonStyle(.link)
                .disabled(viewModel.snapshot.example == nil)
                .accessibilityLabel("换一句")
            }

            if let example = viewModel.snapshot.example {
                VStack(alignment: .leading, spacing: 8) {
                    HighlightedExampleText(example: example)
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(example.chinese)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("当前词书暂无可展示的例句")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func searchSection(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                bookPicker.frame(maxWidth: compact ? 155 : 260, alignment: .leading)
                Spacer(minLength: 0)
                searchField(compact: compact)
                    .frame(maxWidth: 380)
            }
            if !searchSuggestions.isEmpty { suggestions }
        }
    }

    private func searchField(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button { isSearchFocused = true } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索全部词书")
            .keyboardShortcut("f")

            TextField(compact ? "搜索全部词书" : "搜索单词、假名或中文释义", text: $searchText)
                .textFieldStyle(.plain)
                .focused($isSearchFocused)
                .onSubmit {
                    openHighlightedSearchSuggestion()
                }

            if !searchText.isEmpty {
                Button {
                    clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("清空搜索")
            } else if !compact && !isSearchFocused {
                Text("⌘F").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(.quaternary)
        }
        .onChange(of: searchText) {
            scheduleSearchRefresh()
        }
        .onExitCommand {
            if isSearchFocused || !searchText.isEmpty {
                closeSearchSuggestions()
                isSearchFocused = false
            }
        }
        .onMoveCommand { direction in
            moveSearchHighlight(direction)
        }
    }

    private var suggestions: some View {
        VStack(spacing: 0) {
            ForEach(searchSuggestions) { suggestion in
                Button {
                    openSearchSuggestion(suggestion)
                } label: {
                    HomeSearchSuggestionRow(suggestion: suggestion)
                }
                .buttonStyle(.plain)
                .background(
                    suggestion.id == highlightedSuggestionID
                        ? Color.accentColor.opacity(0.14)
                        : Color.clear
                )

                if suggestion.id != searchSuggestions.last?.id {
                    Divider()
                }
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(.quaternary)
        }
    }

    private var reviewForecastSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("未来 7 天复习预测")
                .font(.headline)
            Text("今天含逾期词和稍后到期的重学词。")
                .font(.caption)
                .foregroundStyle(.secondary)
            ReviewForecastChart(buckets: viewModel.snapshot.reviewForecast)
        }
    }

    private func reloadDashboard() {
        guard activeSession == nil else { return }
        refreshID += 1
    }

    private func scheduleSearchRefresh() {
        searchTask?.cancel()
        let trimmedText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            searchSuggestions = []
            highlightedSuggestionID = nil
            PerformanceTrace.event("Home search task", "empty query cancelPrevious=true")
            return
        }

        PerformanceTrace.event("Home search task", "debounce=true cancelPrevious=true")
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else {
                PerformanceTrace.event("Home search task", "cancelled=true")
                return
            }

            await MainActor.run {
                refreshSearchSuggestions()
            }
        }
    }

    private func refreshSearchSuggestions() {
        do {
            searchSuggestions = try searchService.suggestions(
                in: modelContext,
                query: searchText,
                currentWordBookID: viewModel.snapshot.wordBookID
            )
            PerformanceTrace.event("Home search results", "count=\(searchSuggestions.count)")
            highlightedSuggestionID = searchSuggestions.first?.id
            searchErrorMessage = nil
        } catch {
            searchSuggestions = []
            highlightedSuggestionID = nil
            searchErrorMessage = "搜索本地词库失败：\(error.localizedDescription)"
        }
    }

    private func openHighlightedSearchSuggestion() {
        guard let suggestion = highlightedSuggestion
            ?? searchSuggestions.first else {
            return
        }

        openSearchSuggestion(suggestion)
    }

    private func openSearchSuggestion(_ suggestion: HomeSearchSuggestion) {
        do {
            selectedSearchWord = try searchService.fetchWord(id: suggestion.wordID, in: modelContext)
            closeSearchSuggestions(keepsText: true)
            searchErrorMessage = nil
        } catch {
            selectedSearchWord = nil
            searchErrorMessage = "读取单词详情失败：\(error.localizedDescription)"
        }
    }

    private func clearSearch() {
        searchText = ""
        closeSearchSuggestions()
        selectedSearchWord = nil
        searchErrorMessage = nil
        isSearchFocused = false
    }

    private func closeSearchSuggestions(keepsText: Bool = false) {
        searchTask?.cancel()
        if !keepsText {
            searchText = ""
        }
        searchSuggestions = []
        highlightedSuggestionID = nil
    }

    private func closeSearchFromOutside() {
        guard isSearchFocused || !searchSuggestions.isEmpty else {
            return
        }

        isSearchFocused = false
        closeSearchSuggestions(keepsText: true)
    }

    private var highlightedSuggestion: HomeSearchSuggestion? {
        guard let highlightedSuggestionID else {
            return nil
        }

        return searchSuggestions.first { $0.id == highlightedSuggestionID }
    }

    private func moveSearchHighlight(_ direction: MoveCommandDirection) {
        guard isSearchFocused, !searchSuggestions.isEmpty else {
            return
        }

        let currentIndex = highlightedSuggestionID.flatMap { id in
            searchSuggestions.firstIndex { $0.id == id }
        } ?? 0

        switch direction {
        case .down:
            highlightedSuggestionID = searchSuggestions[min(currentIndex + 1, searchSuggestions.count - 1)].id
        case .up:
            highlightedSuggestionID = searchSuggestions[max(currentIndex - 1, 0)].id
        default:
            break
        }
    }
}

private struct HomeSearchSuggestionRow: View {
    let suggestion: HomeSearchSuggestion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(suggestion.expression)
                    .font(.headline)
                    .lineLimit(1)

                Text(suggestion.reading)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 120, alignment: .leading)

            Text(suggestion.meaningChinese)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 12)

            Text(suggestion.wordBookName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

private struct HomeSearchWordDetailView: View {
    let word: VocabularyWord
    let onSwitchWordBook: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(word.japanese)
                        .font(.largeTitle.weight(.semibold))
                    Text(word.kana)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if word.isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("已收藏")
                }
            }

            DetailGrid(rows: detailRows)

            if !word.exampleJapanese.isEmpty || !word.exampleChinese.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if !word.exampleJapanese.isEmpty {
                        Text(word.exampleJapanese)
                            .font(.title3)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !word.exampleChinese.isEmpty {
                        Text(word.exampleChinese)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }

                    }
                    .padding(24)
                }

            Divider()
            HStack {
                if let wordBookID = word.wordBook?.id {
                    Button {
                        onSwitchWordBook(wordBookID)
                        dismiss()
                    } label: {
                        Label("切换到该词书", systemImage: "arrow.left.arrow.right")
                    }
                }

                Spacer()
                Button("关闭") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            .background(.bar)
        }
        .frame(minWidth: 400, idealWidth: 620, maxWidth: 720, minHeight: 360, idealHeight: 600, maxHeight: 720)
    }

    private var detailRows: [(String, String)] {
        var rows: [(String, String)] = [
            ("中文释义", word.chineseMeaning),
            ("词性", word.partOfSpeech),
            ("JLPT", word.jlptLevel),
            ("词书", word.wordBook?.name ?? "未归属词书"),
            ("学习状态", word.progress?.state.displayName ?? LearningState.new.displayName)
        ]

        if let dueAt = word.progress?.dueAt {
            rows.append(("下次复习", NextReviewDateFormatter.string(for: dueAt)))
        }

        if !word.tags.isEmpty {
            rows.append(("标签", word.tags.joined(separator: " / ")))
        }

        return rows.filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

private struct DetailGrid: View {
    let rows: [(String, String)]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
            ForEach(rows, id: \.0) { row in
                GridRow {
                    Text(row.0)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(row.1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct HighlightedExampleText: View {
    let example: HomeExample
    private let highlightingService = ExampleHighlightingService()

    var body: some View {
        Text(highlightedText)
    }

    private var highlightedText: AttributedString {
        var attributedString = AttributedString()

        for segment in highlightingService.segments(in: example.japanese, target: example.expression) {
            var segmentString = AttributedString(segment.text)
            if segment.isHighlighted {
                segmentString.inlinePresentationIntent = .stronglyEmphasized
            }
            attributedString += segmentString
        }

        return attributedString
    }
}

private struct ReviewForecastChart: View {
    let buckets: [ReviewForecastBucket]

    private var maximum: Int {
        max(1, buckets.map(\.reviewCount).max() ?? 1)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(buckets) { bucket in
                VStack(spacing: 6) {
                    Text("\(bucket.reviewCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(bucket.reviewCount == 0 ? Color.secondary.opacity(0.16) : Color.accentColor)
                        .frame(
                            height: bucket.reviewCount == 0
                                ? 4
                                : max(8, CGFloat(bucket.reviewCount) / CGFloat(maximum) * 68)
                        )
                    Text(label(for: bucket))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(label(for: bucket))，预计复习 \(bucket.reviewCount) 个词")
            }
        }
        .frame(height: 110, alignment: .bottom)
    }

    private func label(for bucket: ReviewForecastBucket) -> String {
        switch bucket.dayOffset {
        case 0: return "今天"
        case 1: return "明天"
        default: return "\(bucket.dayOffset)天后"
        }
    }
}

private struct WordBookPickerSheet: View {
    let wordBooks: [WordBook]
    @Binding var selectedWordBookID: String
    let onManage: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("切换词书")
                .font(.title3.weight(.semibold))

            List(wordBooks, id: \.id) { wordBook in
                Button {
                    selectedWordBookID = wordBook.id.uuidString
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(wordBook.name)
                                .lineLimit(1)
                            if !wordBook.bookDescription.isEmpty {
                                Text(wordBook.bookDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        if selectedWordBookID == wordBook.id.uuidString {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 220)

            HStack {
                Button("词书管理", action: onManage)

                Spacer()

                Button("关闭") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(minWidth: 340, idealWidth: 420, maxWidth: 520, minHeight: 300, idealHeight: 360, maxHeight: 520)
    }
}

#Preview {
    TodayStudyView()
        .modelContainer(PreviewModelContainer.make())
        .frame(width: 760, height: 640)
}
