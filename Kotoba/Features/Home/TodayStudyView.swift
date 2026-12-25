//
//  TodayStudyView.swift
//  Kotoba
//
//  Created by Codex on 2026/6/16.
//

import SwiftData
import SwiftUI

struct TodayStudyView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.studySessions) private var sessions
    @Environment(\.automaticBackups) private var automaticBackups
    @AppStorage(AppSettings.studyGroupNewWordCountKey) private var studyGroupNewWordCount = AppSettings.defaultStudyGroupNewWordCount
    @AppStorage(AppSettings.reviewGroupWordCountKey) private var reviewGroupWordCount = AppSettings.defaultReviewGroupWordCount
    @AppStorage(AppSettings.selectedWordBookIDKey) private var selectedWordBookID = ""
    @StateObject private var viewModel = HomeDashboardViewModel()
    @State private var activeSession: StudySessionViewModel?
    @State private var studyPrompt: StudyPrompt?
    @State private var showsStudyPrompt = false
    @State private var studyError: String?
    @State private var isWordBookPickerPresented = false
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
        PageScaffold(title: "今日学习", subtitle: "选择当前词书，开始新词学习或到期复习。") {
            Group {
                if let activeSession {
                    studySessionView(for: activeSession)
                } else {
                    dashboard
                }
            }
        }
        .onAppear { sessions?.refresh(in: modelContext) }
        .onDisappear {
            activeSession?.pause()
            activeSession = nil
            searchTask?.cancel()
        }
        .onChange(of: sessions?.owner) {
            if sessions?.owner == nil, activeSession == nil { reloadDashboard() }
        }
        .task(id: selectedWordBookID) {
            reloadDashboard()
        }
        .onChange(of: automaticBackups?.isReady) {
            // The first dashboard task can run before the bundled books are inserted.
            if automaticBackups?.isReady == true, activeSession == nil {
                sessions?.refresh(in: modelContext)
                reloadDashboard()
            }
        }
        .onChange(of: automaticBackups?.restoreVersion) {
            if activeSession == nil { reloadDashboard() }
        }
        .onChange(of: studyGroupNewWordCount) {
            reloadDashboard()
        }
        .onChange(of: reviewGroupWordCount) {
            reloadDashboard()
        }
        .onChange(of: selectedWordBookID) {
            scheduleSearchRefresh()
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
            "首页加载失败",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        viewModel.errorMessage = nil
                    }
                }
            )
        ) {
            Button("好") {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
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
        let releasesGroup = sessions?.owner != nil
        activeSession?.pause()
        activeSession = nil
        if !releasesGroup { reloadDashboard() }
    }

    private func requestStudy(_ mode: StudySession.Mode? = nil, resumeOnly: Bool = false) {
        guard let sessions else { return }
        closeSearchFromOutside()
        sessions.refresh(in: modelContext)
        if sessions.hasGroup {
            let prompt = StudyPrompt(
                sessions: sessions, currentBook: viewModel.snapshot.wordBookID, newMode: mode,
                resumeOnly: resumeOnly
            )
            if resumeOnly, prompt.canResume, prompt.conflicts.isEmpty, !prompt.switchesBook {
                resume(prompt)
            } else {
                studyPrompt = prompt
                showsStudyPrompt = true
            }
        } else if let mode, !sessions.isBlocked {
            start(mode, sessions: sessions)
        }
    }

    private func start(_ mode: StudySession.Mode, sessions: StudySessionCoordinator) {
        guard let bookID = viewModel.snapshot.wordBookID else { return }
        let model = StudySessionViewModel(coordinator: sessions)
        model.loadSession(
            context: modelContext, wordBookID: bookID, mode: mode,
            studyGroupNewWordCount: studyGroupNewWordCount, reviewGroupWordCount: reviewGroupWordCount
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
            if let mode = prompt.newMode { start(mode, sessions: sessions) }
        } catch {
            studyError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let sessions {
                    StudyResumeSection(
                        sessions: sessions,
                        allowsShortcut: !isSearchFocused && !showsStudyPrompt && !isWordBookPickerPresented
                            && selectedSearchWord == nil && studyError == nil && searchErrorMessage == nil
                            && viewModel.errorMessage == nil,
                        onResume: { requestStudy(resumeOnly: true) },
                        onDiscard: { requestStudy() }
                    )
                }
                if viewModel.snapshot.wordBookID == nil {
                    noWordBookState
                } else {
                    currentWordBookHeader
                        .onTapGesture {
                            closeSearchFromOutside()
                        }
                    searchSection
                    randomExampleSection
                        .onTapGesture {
                            closeSearchFromOutside()
                        }
                    entrySection
                        .disabled(sessions?.owner != nil || sessions?.isImporting == true
                            || sessions?.writeError != nil || sessions?.readError != nil)
                        .onTapGesture {
                            closeSearchFromOutside()
                        }
                    if let bookID = viewModel.snapshot.wordBookID {
                        MistakePracticeSection(bookID: bookID, bookName: viewModel.snapshot.wordBookName)
                            .id(bookID)
                            .disabled(sessions?.isImporting == true)
                    }
                    todayStatsSection
                        .onTapGesture {
                            closeSearchFromOutside()
                        }
                    reviewForecastSection
                        .onTapGesture {
                            closeSearchFromOutside()
                        }
                    if viewModel.snapshot.isBuiltInWordBook {
                        builtInAttribution
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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

    private var noWordBookState: some View {
        EmptyStateView(
            systemImage: "books.vertical",
            title: "还没有词书",
            message: "请先导入一个 CSV 词书开始学习。"
        )
        .overlay(alignment: .bottom) {
            Button {
                onOpenWordBookManagement()
            } label: {
                Label("导入词书", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("导入词书")
            .padding(.top, 140)
        }
    }

    private var currentWordBookHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("当前词书")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(viewModel.snapshot.wordBookName)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                if !viewModel.snapshot.wordBookDescription.isEmpty {
                    Text(viewModel.snapshot.wordBookDescription)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 12)

            Button {
                isWordBookPickerPresented = true
            } label: {
                Label("切换词书", systemImage: "arrow.left.arrow.right")
            }
            .accessibilityLabel("切换词书")

            Button {
                onOpenWordBookManagement()
            } label: {
                Label("进入词书", systemImage: "book")
            }
            .accessibilityLabel("进入词书")
        }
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
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("搜索全部词书中的单词、假名或中文释义……", text: $searchText)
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
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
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

            if !searchSuggestions.isEmpty {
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
        }
    }

    private var entrySection: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                learningButton
                reviewButton
            }

            VStack(spacing: 12) {
                learningButton
                reviewButton
            }
        }
    }

    private var learningButton: some View {
        Button {
            guard viewModel.canStartLearning else {
                return
            }

            requestStudy(.newWordsOnly)
        } label: {
            Label("学习新词", systemImage: "sparkle.magnifyingglass")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcutIf(!isSearchFocused, "l", modifiers: [])
        .disabled(!viewModel.canStartLearning)
        .help(viewModel.canStartLearning ? "学习当前词书的新词" : "本词书暂无新词")
        .accessibilityLabel("学习新词")
    }

    private var reviewButton: some View {
        Button {
            guard viewModel.canStartReview else {
                return
            }

            requestStudy(.dueReviewsOnly)
        } label: {
            Label("复习旧词", systemImage: "clock.arrow.circlepath")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .keyboardShortcutIf(!isSearchFocused, "r", modifiers: [])
        .disabled(!viewModel.canStartReview)
        .help(viewModel.canStartReview ? "复习当前词书中已经到期的单词" : "当前暂无待复习单词")
        .accessibilityLabel("复习旧词")
    }

    private var todayStatsSection: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
            HomeMetricView(title: "剩余新词", value: "\(viewModel.snapshot.remainingNewWordCount)")
            HomeMetricView(title: "当前待复习", value: "\(viewModel.snapshot.dueReviewCount)")
            HomeMetricView(title: "词书总词数", value: "\(viewModel.snapshot.totalWordCount)")
            HomeMetricView(title: "复习中", value: "\(viewModel.snapshot.reviewingWordCount)")
            HomeMetricView(title: "已熟练", value: "\(viewModel.snapshot.masteredWordCount)")
        }
    }

    private var reviewForecastSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("未来 7 天复习预测")
                .font(.headline)
            Text("逾期项目计入今天；新词、已熟练和已归档词条不计入预测。")
                .font(.caption)
                .foregroundStyle(.secondary)
            ReviewForecastChart(buckets: viewModel.snapshot.reviewForecast)
        }
    }

    private func reloadDashboard() {
        viewModel.load(
            context: modelContext,
            selectedWordBookID: selectedWordBookID
        ) { resolvedID in
            selectedWordBookID = resolvedID
        }
        scheduleSearchRefresh()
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

private struct HomeMetricView: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(value)
                .font(.title2.monospacedDigit().weight(.semibold))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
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
                                : max(8, CGFloat(bucket.reviewCount) / CGFloat(maximum) * 82)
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
        .frame(height: 126, alignment: .bottom)
        .padding(14)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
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
