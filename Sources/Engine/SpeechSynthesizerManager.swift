import Foundation
import AVFoundation
import MediaPlayer
import Combine
#if canImport(UIKit)
import UIKit
#endif

public final class SpeechSynthesizerManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    public static let shared = SpeechSynthesizerManager()
    
    @Published public var isSpeaking: Bool = false {
        didSet { updateListeningClock() }
    }
    @Published public var isPaused: Bool = false {
        didSet { updateListeningClock() }
    }
    @Published public var isLoadingAudio: Bool = false
    @Published public var currentParagraphIndex: Int = 0
    @Published public var speechRateMultiplier: Float = 1.0
    @Published public var selectedVoice: NeuralVoiceActor = .yunxi
    @Published public var expressiveStyle: SpeechExpressiveStyle = .multiRoleDrama
    @Published public var sleepTimerMinutes: Int? = nil
    @Published public var sleepTimerMode: SleepTimerMode = .off
    @Published public private(set) var activeSpeakerLabel: String = "旁白"
    @Published public private(set) var auditioningVoice: NeuralVoiceActor? = nil
    private let dialogueMemory = ChapterDialogueMemory()
    private var sleepDeadline: Date? = nil
    private var sleepFadeTimer: Timer? = nil
    /// Incremented by every full `stop()`. Async chapter-load completions compare this value
    /// against the one captured when the switch started, so a stop during loading (including
    /// lock-screen / remote-control stop) suppresses the automatic resume.
    @Published public private(set) var sessionStopCount: Int = 0
    
    public var onParagraphChanged: ((Int) -> Void)?
    public var onChapterFinished: (() -> Void)?
    private var readerAttachmentID: UUID?
    
    @Published public private(set) var currentBookTitle: String = "云卷"
    @Published public private(set) var currentChapterTitle: String = "正在朗读"
    
    /// Book / TOC / chapter currently being read aloud.
    /// Lets the engine keep advancing chapters on its own after the reader page is closed.
    public struct ReadingContext {
        public var book: Book
        public var chapters: [Chapter]
        public var chapterIndex: Int
        public let writeToken: BookWriteToken
    }
    @Published public private(set) var context: ReadingContext?
    public private(set) var isSuspendedForTransition: Bool = false
    private var forcePauseNextTransitionStart: Bool = false
    private(set) var detachedAdvanceTask: Task<Void, Never>?
    private let storage: StorageManager
    private let usesSystemAudio: Bool
    typealias ChapterLoader = (Chapter, BookSource, String, String?) async throws -> CompleteChapterContent
    private let chapterLoader: ChapterLoader
    private var playbackID = UUID()
    private var paragraphWorkID = UUID()
    private var interruptionPolicy = SpeechInterruptionPolicy()

    private struct WorkToken {
        let playback: UUID
        let paragraph: UUID
        let stopCount: Int
        let contextIdentity: String?
        let bookWrite: BookWriteToken?
    }

    private static func identity(_ context: ReadingContext?) -> String? {
        guard let context else { return nil }
        let chapterURL = context.chapters.indices.contains(context.chapterIndex)
            ? context.chapters[context.chapterIndex].url : ""
        return [context.book.id, context.book.sourceUrl, context.book.bookUrl,
                String(context.chapterIndex), chapterURL].joined(separator: "\n")
    }

    private func workToken() -> WorkToken {
        WorkToken(playback: playbackID, paragraph: paragraphWorkID, stopCount: sessionStopCount,
                  contextIdentity: Self.identity(context), bookWrite: context?.writeToken)
    }

    private func accepts(_ token: WorkToken) -> Bool {
        token.playback == playbackID && token.paragraph == paragraphWorkID
            && token.stopCount == sessionStopCount && token.contextIdentity == Self.identity(context)
            && (token.bookWrite.map { storage.acceptsBookWrite($0) } ?? true)
    }
    
    public func setContext(book: Book, chapters: [Chapter], chapterIndex: Int) {
        guard chapters.indices.contains(chapterIndex) else { return }
        if let old = context, old.book.id == book.id, old.book.sourceUrl == book.sourceUrl,
           old.book.bookUrl == book.bookUrl, old.chapterIndex == chapterIndex,
           old.chapters.indices.contains(chapterIndex), old.chapters[chapterIndex].url == chapters[chapterIndex].url {
            // Retain the original write generation: deletion/re-addition must not revive this session.
            context = ReadingContext(book: book, chapters: chapters, chapterIndex: chapterIndex,
                                     writeToken: old.writeToken)
            return
        }
        if let old = context {
            let sameBook = old.book.id == book.id
                && old.book.sourceUrl == book.sourceUrl
                && old.book.bookUrl == book.bookUrl
            if isSpeaking || (!sameBook && isSuspendedForTransition) {
                stop()
            } else {
                detachedAdvanceTask?.cancel()
                detachedAdvanceTask = nil
                stopCurrentPlaybackOnly()
            }
        }
        dialogueMemory.reset()
        context = ReadingContext(book: book, chapters: chapters, chapterIndex: chapterIndex,
                                 writeToken: storage.bookWriteToken(for: book))
    }

    /// Called before a book is removed. Stop its detached work as well as the visible player.
    @discardableResult
    public func stopIfReading(book: Book) -> Bool {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                _ = self?.stopIfReading(book: book)
            }
            return false
        }
        guard let current = context?.book,
              current.id == book.id
                || (current.title == book.title
                    && current.author == book.author
                    && LocalBookStorage.isLocalBook(current) == LocalBookStorage.isLocalBook(book)) else { return false }
        stop()
        context = nil
        detachReader()
        return true
    }
    
    /// Attaches reader callbacks and returns an ownership token so `detachReader(token:)` only clears its own callbacks.
    @discardableResult
    public func attachReader(onParagraphChanged: @escaping (Int) -> Void, onChapterFinished: @escaping () -> Void) -> UUID {
        let token = UUID()
        readerAttachmentID = token
        self.onParagraphChanged = onParagraphChanged
        self.onChapterFinished = onChapterFinished
        return token
    }

    /// Called by the reader page when it is closed: callbacks referencing the closed page are dropped,
    /// and the engine continues on its own using `context` if active; otherwise releases idle chapter memory.
    public func detachReader(token: UUID? = nil) {
        if let token, readerAttachmentID != token { return }
        readerAttachmentID = nil
        onParagraphChanged = nil
        onChapterFinished = nil
        if !isSpeaking && !isSuspendedForTransition {
            context = nil
        }
    }
    
    /// Remote controls can toggle an active session, but cannot start a stopped session's old text.
    @discardableResult
    public func resumeOrPause() -> Bool {
        guard isSpeaking, !paragraphs.isEmpty else { return false }
        togglePlayPause(paragraphs: paragraphs, currentIndex: currentParagraphIndex)
        return true
    }
    
    private func handleChapterFinished(token: WorkToken? = nil) {
        guard isSpeaking, token.map({ accepts($0) }) ?? true else { return }
        if sleepTimerMode == .endOfChapter {
            stop()
            return
        }
        renewBackgroundTaskAssertion()
        startKeepAliveAudio()
        if let callback = onChapterFinished {
            callback()
        } else {
            advanceChapterDetached()
        }
    }
    
    private func saveDetachedProgress(paragraphIndex: Int) {
        guard isSpeaking, let ctx = context, ctx.chapters.indices.contains(ctx.chapterIndex),
              storage.acceptsBookWrite(ctx.writeToken) else { return }
        storage.updateBookProgress(
            bookId: ctx.book.id,
            bookTitle: ctx.book.title,
            bookAuthor: ctx.book.author,
            chapterIndex: ctx.chapterIndex,
            chapterTitle: ctx.chapters[ctx.chapterIndex].title,
            totalChapters: ctx.chapters.count,
            paragraphIndex: paragraphIndex,
            writeToken: ctx.writeToken
        )
    }
    
    /// Loads the next chapter (cache first, then network) and continues reading — no reader page required
    private func advanceChapterDetached() {
        guard isSpeaking, let baseCtx = context, storage.acceptsBookWrite(baseCtx.writeToken) else { stop(); return }
        let nextIdx = baseCtx.chapterIndex + 1
        guard nextIdx < baseCtx.chapters.count else { stop(); return }
        let chapter = baseCtx.chapters[nextIdx]
        let book = baseCtx.book
        
        isLoadingAudio = true
        detachedAdvanceTask?.cancel()
        let token = workToken()
        detachedAdvanceTask = Task { [weak self] in
            guard let self = self else { return }
            let storage = self.storage
            var text: String? = storage.getCachedChapter(bookId: book.id, chapterIndex: chapter.index, chapterURL: chapter.url, sourceURL: book.sourceUrl)
            if text == nil {
                let source = await MainActor.run {
                    storage.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
                        ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)
                }
                let nextURL = nextIdx + 1 < baseCtx.chapters.count ? baseCtx.chapters[nextIdx + 1].url : nil
                if let content = try? await self.chapterLoader(chapter, source, book.bookUrl, nextURL),
                   !Task.isCancelled {
                    let accepted = await MainActor.run {
                        guard self.accepts(token), self.isSpeaking else { return false }
                        _ = storage.saveChapterCache(bookId: book.id, chapterIndex: chapter.index,
                                                     content: content, writeToken: baseCtx.writeToken)
                        return self.accepts(token)
                    }
                    if accepted { text = content.text }
                }
            }
            guard !Task.isCancelled else { return }
            let loadedText = text
            await MainActor.run {
                guard self.accepts(token), self.isSpeaking else { return }
                if self.sleepTimerMode == .endOfChapter {
                    self.stop()
                    return
                }
                self.isLoadingAudio = false
                // A reader page may have re-attached while we were loading — let it take over
                if let callback = self.onChapterFinished {
                    callback()
                    return
                }
                guard self.isSpeaking, let content = loadedText else {
                    self.stop()
                    return
                }
                let paras = ChapterTextFormatter.paragraphs(from: content, config: storage.readerConfig)
                guard !paras.isEmpty else { self.stop(); return }
                var newCtx = baseCtx
                newCtx.chapterIndex = nextIdx
                self.context = newCtx
                self.saveDetachedProgress(paragraphIndex: 0)
                self.startReading(paragraphs: paras, fromIndex: 0, bookTitle: book.title,
                                  chapterTitle: chapter.title, initiallyPaused: self.isPaused)
            }
        }
    }
    
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var audioPlayerToken: WorkToken?
    private var activeSpokenText: String?
    private var activeUtterance: AVSpeechUtterance?
    private var utteranceToken: WorkToken?
    /// Continuous silent audio keep-alive player that prevents iOS from suspending the app
    /// between paragraphs or during async online neural TTS / chapter network fetches when screen is locked
    private var keepAlivePlayer: AVAudioPlayer?
    private var speakingTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var prefetchedAudio: [Int: (revision: Int, data: Data)] = [:]
    private var auditionTask: Task<Void, Never>?
    private var auditionPlayer: AVAudioPlayer?
    private var auditionSynthesizer: AVSpeechSynthesizer?
    private var auditionUtterance: AVSpeechUtterance?
    private var auditionToken = UUID()
    
    #if canImport(UIKit)
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    #endif
    
    private var paragraphs: [String] = []
    private var sleepTimer: Timer?
    private var isStoppingManually = false
    private let nowProvider: () -> Date
    private let listeningRecorder: (Int, Date) -> Void
    private var activeListeningStart: Date? = nil

    deinit {
        auditionTask?.cancel()
        auditionPlayer?.stop()
        auditionSynthesizer?.stopSpeaking(at: .immediate)
        settleListeningClock(keepRunning: false)
        sleepTimer?.invalidate()
        sleepFadeTimer?.invalidate()
    }
    
    private override convenience init() {
        self.init(testing: false)
    }

    /// Tests use an isolated store and inert audio transport while exercising real notifications,
    /// queued paragraph callbacks and detached chapter loading.
    init(
        testing: Bool,
        storage: StorageManager = .shared,
        chapterLoader: ChapterLoader? = nil,
        nowProvider: @escaping () -> Date = Date.init,
        onRecordListeningSeconds: ((Int, Date) -> Void)? = nil
    ) {
        self.storage = storage
        usesSystemAudio = !testing
        self.nowProvider = nowProvider
        if let onRecordListeningSeconds {
            self.listeningRecorder = onRecordListeningSeconds
        } else if testing {
            self.listeningRecorder = { _, _ in }
        } else {
            self.listeningRecorder = { seconds, date in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        ReadingStatsStore.shared.recordListening(seconds: seconds, on: date)
                    }
                } else {
                    Task { @MainActor in
                        ReadingStatsStore.shared.recordListening(seconds: seconds, on: date)
                    }
                }
            }
        }
        self.chapterLoader = chapterLoader ?? { chapter, source, referer, nextURL in
            try await ChapterContentLoader.shared.load(chapter: chapter, source: source,
                                                      referer: referer, nextChapterURL: nextURL)
        }
        super.init()
        synthesizer.delegate = self
        if !testing {
            if let savedVoiceRaw = UserDefaults.standard.string(forKey: "LegadoReader_TTSVoice_v3_9"),
               let savedVoice = NeuralVoiceActor(rawValue: savedVoiceRaw) {
                selectedVoice = savedVoice
            }
            if let savedStyleRaw = UserDefaults.standard.string(forKey: "LegadoReader_TTSStyle_v3_9"),
               let savedStyle = SpeechExpressiveStyle(rawValue: savedStyleRaw) {
                expressiveStyle = savedStyle
            }
            let savedRate = UserDefaults.standard.float(forKey: "LegadoReader_TTSRate_v3_9")
            if savedRate >= 0.5 && savedRate <= 2.5 {
                speechRateMultiplier = savedRate
            }
            setupRemoteTransportControls()
            setupSystemNotifications()
        }
    }
    
    // MARK: - Listening Duration Tracking (Background & Lock-Screen Accurate)
    private func updateListeningClock() {
        let active = isSpeaking && !isPaused
        if active {
            if activeListeningStart == nil {
                activeListeningStart = nowProvider()
            }
        } else {
            settleListeningClock(keepRunning: false)
        }
    }

    /// Settles accumulated listening seconds into `ReadingStatsStore` in <= 1h slices
    /// so long lock-screen sessions and cross-midnight playback stay accurate.
    public func checkpointListeningDuration() {
        settleListeningClock(keepRunning: isSpeaking && !isPaused)
    }

    private func settleListeningClock(keepRunning: Bool) {
        guard let start = activeListeningStart else { return }
        let now = nowProvider()
        if now < start {
            // Backward wall-clock jump: reset cleanly without negative delta.
            activeListeningStart = keepRunning ? now : nil
            return
        }
        let totalElapsed = Int(now.timeIntervalSince(start))
        guard totalElapsed > 0 else {
            if !keepRunning {
                activeListeningStart = nil
            }
            return
        }
        // Preserve sub-second remainder while running so short paragraphs never drift.
        let end = start.addingTimeInterval(TimeInterval(totalElapsed))
        activeListeningStart = keepRunning ? end : nil

        let calendar = Calendar.autoupdatingCurrent
        var cursor = start
        while cursor < end {
            let startOfNextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor))
                ?? cursor.addingTimeInterval(3600)
            let nextSliceEnd = min(end, min(cursor.addingTimeInterval(3600), startOfNextDay))
            let chunk = Int(nextSliceEnd.timeIntervalSince(cursor))
            if chunk > 0 {
                listeningRecorder(chunk, cursor)
            }
            if nextSliceEnd <= cursor { break }
            cursor = nextSliceEnd
        }
    }

    // MARK: - Audio Session & Background Keep-Alive Engine
    private func configureAudioSession() {
        guard usesSystemAudio else { return }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .spokenAudio,
                options: []
            )
            try session.setActive(true, options: [])
        } catch {
            try? session.setCategory(.playback)
            try? session.setActive(true)
        }
        #endif
    }
    
    private func startKeepAliveAudio() {
        guard usesSystemAudio else { return }
        configureAudioSession()
        if let kp = keepAlivePlayer {
            if !kp.isPlaying {
                kp.play()
            }
            return
        }
        let wavData = Self.makeSilentWavData(durationSeconds: 2, sampleRate: 8000)
        if let player = try? AVAudioPlayer(data: wavData) {
            player.numberOfLoops = -1
            player.volume = 0.01
            player.prepareToPlay()
            player.play()
            self.keepAlivePlayer = player
        }
    }
    
    private func stopKeepAliveAudio() {
        keepAlivePlayer?.stop()
        keepAlivePlayer = nil
    }
    
    private func renewBackgroundTaskAssertion() {
        guard usesSystemAudio else { return }
        #if canImport(UIKit)
        let app = UIApplication.shared
        let oldId = backgroundTaskId
        final class TaskIDBox: @unchecked Sendable {
            private let lock = NSLock()
            private var id: UIBackgroundTaskIdentifier = .invalid
            private var expiredBeforeSet = false

            func markExpired() -> UIBackgroundTaskIdentifier {
                lock.lock(); defer { lock.unlock() }
                let existing = id
                if existing != .invalid {
                    id = .invalid
                    return existing
                }
                expiredBeforeSet = true
                return .invalid
            }

            func store(_ newId: UIBackgroundTaskIdentifier) -> Bool {
                lock.lock(); defer { lock.unlock() }
                if expiredBeforeSet {
                    return false
                }
                id = newId
                return true
            }
        }
        let box = TaskIDBox()
        let newTaskId = app.beginBackgroundTask(withName: "LegadoReaderTTSKeepAlive") { [weak self] in
            let expiredId = box.markExpired()
            if expiredId != .invalid {
                app.endBackgroundTask(expiredId)
            }
            DispatchQueue.main.async {
                if expiredId != .invalid, self?.backgroundTaskId == expiredId {
                    self?.backgroundTaskId = .invalid
                }
            }
        }
        if newTaskId != .invalid && !box.store(newTaskId) {
            app.endBackgroundTask(newTaskId)
            backgroundTaskId = .invalid
        } else {
            backgroundTaskId = newTaskId
        }
        if oldId != .invalid {
            app.endBackgroundTask(oldId)
        }
        #endif
    }
    
    private func endBackgroundTaskAssertion() {
        guard usesSystemAudio else { return }
        #if canImport(UIKit)
        if backgroundTaskId != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskId)
            backgroundTaskId = .invalid
        }
        #endif
    }
    
    // MARK: - Lock Screen & Control Center Media Player (MPNowPlayingInfoCenter)
    private func setupRemoteTransportControls() {
        #if os(iOS)
        let commandCenter = MPRemoteCommandCenter.shared()
        
        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if Thread.isMainThread {
                if self.isSpeaking && self.isPaused {
                    self.togglePlayPause(paragraphs: self.paragraphs, currentIndex: self.currentParagraphIndex)
                    return .success
                }
                return .commandFailed
            }
            DispatchQueue.main.async {
                if self.isSpeaking && self.isPaused {
                    self.togglePlayPause(paragraphs: self.paragraphs, currentIndex: self.currentParagraphIndex)
                }
            }
            return .success
        }
        
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if Thread.isMainThread {
                return self.pauseByUser() ? .success : .commandFailed
            }
            DispatchQueue.main.async { _ = self.pauseByUser() }
            return .success
        }
        
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if Thread.isMainThread {
                return self.resumeOrPause() ? .success : .commandFailed
            }
            DispatchQueue.main.async { _ = self.resumeOrPause() }
            return .success
        }
        
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if Thread.isMainThread {
                guard self.isSpeaking else { return .commandFailed }
                self.skipNext()
                return .success
            }
            DispatchQueue.main.async { if self.isSpeaking { self.skipNext() } }
            return .success
        }
        
        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if Thread.isMainThread {
                guard self.isSpeaking else { return .commandFailed }
                self.skipPrevious()
                return .success
            }
            DispatchQueue.main.async { if self.isSpeaking { self.skipPrevious() } }
            return .success
        }

        commandCenter.skipForwardCommand.isEnabled = true
        commandCenter.skipForwardCommand.preferredIntervals = [15]
        commandCenter.skipForwardCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if Thread.isMainThread {
                guard self.isSpeaking else { return .commandFailed }
                self.skipNext()
                return .success
            }
            DispatchQueue.main.async { if self.isSpeaking { self.skipNext() } }
            return .success
        }

        commandCenter.skipBackwardCommand.isEnabled = true
        commandCenter.skipBackwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            if Thread.isMainThread {
                guard self.isSpeaking else { return .commandFailed }
                self.skipPrevious()
                return .success
            }
            DispatchQueue.main.async { if self.isSpeaking { self.skipPrevious() } }
            return .success
        }
        #endif
    }
    
    private func setupSystemNotifications() {
        #if os(iOS)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidEnterBackground(_:)),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        #endif
    }

    @objc func handleAudioRouteChange(_ notification: Notification) {
        #if os(iOS)
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue),
              reason == .oldDeviceUnavailable else { return }
        if Thread.isMainThread {
            _ = pauseByUser()
        } else {
            DispatchQueue.main.async { [weak self] in _ = self?.pauseByUser() }
        }
        #endif
    }
    
    @objc func handleAudioInterruption(_ notification: Notification) {
        #if os(iOS)
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.handleAudioInterruption(notification)
            }
            return
        }
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        
        switch type {
        case .began:
            interruptionPolicy.began(wasPlaying: isSpeaking && !isPaused,
                                     session: sessionStopCount, playback: playbackID)
            if isSpeaking && !isPaused {
                isPaused = true
                audioPlayer?.pause()
                if synthesizer.isSpeaking {
                    synthesizer.pauseSpeaking(at: .word)
                }
                stopKeepAliveAudio()
                endBackgroundTaskAssertion()
                updateNowPlayingInfo()
            } else if isSuspendedForTransition {
                forcePauseNextTransitionStart = true
                stopKeepAliveAudio()
                endBackgroundTaskAssertion()
                updateNowPlayingInfo()
            }
        case .ended:
            let options = (userInfo[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            if interruptionPolicy.consume(systemAllowsResume: options.contains(.shouldResume),
                session: sessionStopCount, playback: playbackID, isSpeaking: isSpeaking, isPaused: isPaused) {
                stopAudition()
                isPaused = false
                guard usesSystemAudio else { return }
                configureAudioSession()
                startKeepAliveAudio()
                renewBackgroundTaskAssertion()
                if let player = audioPlayer, player.play() {
                    // Resumed active player cleanly
                } else if synthesizer.isPaused {
                    synthesizer.continueSpeaking()
                } else {
                    audioPlayer = nil
                    audioPlayerToken = nil
                    speakParagraph(at: currentParagraphIndex)
                }
                updateNowPlayingInfo()
            }
        @unknown default:
            break
        }
        #endif
    }
    
    @objc private func handleDidEnterBackground(_ notification: Notification) {
        if isSpeaking && !isPaused {
            configureAudioSession()
            startKeepAliveAudio()
            renewBackgroundTaskAssertion()
            updateNowPlayingInfo()
        }
    }
    
    public func updateNowPlayingMetadata(bookTitle: String, chapterTitle: String) {
        self.currentBookTitle = bookTitle
        self.currentChapterTitle = chapterTitle
        if isSpeaking {
            updateNowPlayingInfo()
        }
    }
    
    private func updateNowPlayingInfo() {
        guard usesSystemAudio else { return }
        #if os(iOS)
        var info = [String: Any]()
        info[MPMediaItemPropertyTitle] = currentChapterTitle.isEmpty ? currentBookTitle : currentChapterTitle
        info[MPMediaItemPropertyArtist] = "\(currentBookTitle) · \(selectedVoice.shortName) · \(expressiveStyle.shortName)"
        let total = max(1, paragraphs.count)
        let current = min(currentParagraphIndex + 1, total)
        info[MPMediaItemPropertyAlbumTitle] = "第 \(current)/\(total) 段"
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(currentParagraphIndex)
        info[MPMediaItemPropertyPlaybackDuration] = Double(total)
        info[MPNowPlayingInfoPropertyPlaybackRate] = (isSpeaking && !isPaused) ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #endif
    }
    
    // MARK: - Playback Controls
    public func startReading(paragraphs: [String], fromIndex: Int = 0, bookTitle: String? = nil,
                             chapterTitle: String? = nil, initiallyPaused: Bool = false,
                             ignoreTransitionPause: Bool = false,
                             preservePrefetchedAudio: Bool = false) {
        guard !paragraphs.isEmpty else { return }
        if let context, !storage.acceptsBookWrite(context.writeToken) { stop(); return }
        if let bt = bookTitle, !bt.isEmpty { self.currentBookTitle = bt }
        if let ct = chapterTitle, !ct.isEmpty { self.currentChapterTitle = ct }
        
        let effectiveInitiallyPaused = initiallyPaused
            || (!ignoreTransitionPause && isSuspendedForTransition && forcePauseNextTransitionStart)
        isSuspendedForTransition = false
        forcePauseNextTransitionStart = false

        stopAudition()
        stopCurrentPlaybackOnly()
        
        self.paragraphs = paragraphs
        if !preservePrefetchedAudio {
            self.prefetchedAudio.removeAll()
        }
        if fromIndex == 0 {
            self.dialogueMemory.reset()
            self.activeSpeakerLabel = ""
        }
        let safeIndex = max(0, min(fromIndex, paragraphs.count - 1))
        self.currentParagraphIndex = safeIndex
        self.isPaused = effectiveInitiallyPaused
        self.isSpeaking = true
        if !effectiveInitiallyPaused {
            settleListeningClock(keepRunning: true)
        }
        
        updateNowPlayingInfo()
        if effectiveInitiallyPaused {
            stopKeepAliveAudio()
            endBackgroundTaskAssertion()
            return
        }
        configureAudioSession()
        startKeepAliveAudio()
        renewBackgroundTaskAssertion()
        speakParagraph(at: safeIndex)
    }
    
    public func togglePlayPause(paragraphs: [String], currentIndex: Int) {
        interruptionPolicy.cancel()
        if isSpeaking {
            if isPaused {
                stopAudition()
                isPaused = false
                guard usesSystemAudio else { return }
                configureAudioSession()
                startKeepAliveAudio()
                renewBackgroundTaskAssertion()
                if let player = audioPlayer, player.play() {
                    // Resumed active player cleanly
                } else if synthesizer.isPaused {
                    synthesizer.continueSpeaking()
                } else {
                    audioPlayer = nil
                    audioPlayerToken = nil
                    speakParagraph(at: currentParagraphIndex)
                }
                updateNowPlayingInfo()
            } else {
                isPaused = true
                if let player = audioPlayer, player.isPlaying {
                    player.pause()
                }
                if synthesizer.isSpeaking {
                    synthesizer.pauseSpeaking(at: .word)
                }
                stopKeepAliveAudio()
                endBackgroundTaskAssertion()
                updateNowPlayingInfo()
            }
        } else {
            startReading(paragraphs: paragraphs, fromIndex: currentIndex)
        }
    }

    /// A remote pause received while an interruption already paused audio still expresses
    /// a user intent, and must cancel the system's later automatic-resume permission.
    /// During a suspended chapter transition (e.g., headphone unplug), records a forced pause
    /// so the newly loaded chapter stays paused instead of blasting through the speaker.
    @discardableResult
    public func pauseByUser() -> Bool {
        interruptionPolicy.cancel()
        if !isSpeaking {
            guard isSuspendedForTransition else { return false }
            forcePauseNextTransitionStart = true
            stopKeepAliveAudio()
            endBackgroundTaskAssertion()
            updateNowPlayingInfo()
            return true
        }
        isPaused = true
        audioPlayer?.pause()
        if synthesizer.isSpeaking { synthesizer.pauseSpeaking(at: .word) }
        stopKeepAliveAudio()
        endBackgroundTaskAssertion()
        updateNowPlayingInfo()
        return true
    }
    
    public func stop() {
        stopAudition()
        sessionStopCount += 1
        isSuspendedForTransition = false
        forcePauseNextTransitionStart = false
        detachedAdvanceTask?.cancel()
        detachedAdvanceTask = nil
        stopCurrentPlaybackOnly()
        stopKeepAliveAudio()
        endBackgroundTaskAssertion()
        isSpeaking = false
        isPaused = false
        isLoadingAudio = false
        activeSpeakerLabel = ""
        dialogueMemory.reset()
        paragraphs.removeAll()
        prefetchedAudio.removeAll()
        cancelSleepTimer()
        #if os(iOS)
        if usesSystemAudio {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }
    
    /// Stops the current chapter's audio for a chapter switch while keeping the listening
    /// session alive: the sleep timer, reading context and play/pause intent survive so the
    /// next chapter can resume. Unlike `stop()` this must never cancel the sleep timer.
    public func suspendForChapterTransition(keepAlive: Bool = false) {
        stopAudition()
        detachedAdvanceTask?.cancel()
        detachedAdvanceTask = nil
        stopCurrentPlaybackOnly()
        isSuspendedForTransition = true
        forcePauseNextTransitionStart = false
        if keepAlive {
            renewBackgroundTaskAssertion()
            startKeepAliveAudio()
        } else {
            stopKeepAliveAudio()
            endBackgroundTaskAssertion()
        }
        isSpeaking = false
        isPaused = false
        isLoadingAudio = false
        activeSpeakerLabel = ""
        prefetchedAudio.removeAll()
        #if os(iOS)
        updateNowPlayingInfo()
        #endif
    }
    
    private func stopCurrentPlaybackOnly() {
        playbackID = UUID()
        paragraphWorkID = UUID()
        interruptionPolicy.cancel()
        activeUtterance = nil
        utteranceToken = nil
        audioPlayerToken = nil
        activeSpokenText = nil
        isStoppingManually = true
        speakingTask?.cancel()
        speakingTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        if let player = audioPlayer {
            player.delegate = nil
            player.stop()
            audioPlayer = nil
        }
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isStoppingManually = false
    }
    
    public func skipPrevious() {
        interruptionPolicy.cancel()
        guard isSpeaking, !paragraphs.isEmpty else { return }
        var target = currentParagraphIndex - 1
        while target > 0 {
            let candidate = paragraphs[target]
                .replacingOccurrences(of: "　", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty && !SpeechIntelligenceStore.shared.shouldSkipParagraph(candidate) {
                break
            }
            target -= 1
        }
        startReading(paragraphs: paragraphs, fromIndex: max(0, target), preservePrefetchedAudio: true)
    }
    
    public func skipNext() {
        interruptionPolicy.cancel()
        guard isSpeaking, !paragraphs.isEmpty else { return }
        if currentParagraphIndex + 1 < paragraphs.count {
            startReading(paragraphs: paragraphs, fromIndex: currentParagraphIndex + 1, preservePrefetchedAudio: true)
        } else {
            renewBackgroundTaskAssertion()
            handleChapterFinished()
        }
    }
    
    public func setRate(_ multiplier: Float) {
        guard multiplier.isFinite else { return }
        let clamped = max(0.5, min(2.5, multiplier))
        speechRateMultiplier = clamped
        if usesSystemAudio {
            UserDefaults.standard.set(clamped, forKey: "LegadoReader_TTSRate_v3_9")
        }
        prefetchedAudio.removeAll()
        if isSpeaking && !isPaused {
            startReading(paragraphs: paragraphs, fromIndex: currentParagraphIndex)
        }
    }
    
    public func setVoice(_ voice: NeuralVoiceActor) {
        stopAudition()
        selectedVoice = voice
        if usesSystemAudio {
            UserDefaults.standard.set(voice.rawValue, forKey: "LegadoReader_TTSVoice_v3_9")
        }
        prefetchedAudio.removeAll()
        if isSpeaking && !isPaused {
            startReading(paragraphs: paragraphs, fromIndex: currentParagraphIndex)
        }
    }

    public func setExpressiveStyle(_ style: SpeechExpressiveStyle) {
        expressiveStyle = style
        if usesSystemAudio {
            UserDefaults.standard.set(style.rawValue, forKey: "LegadoReader_TTSStyle_v3_9")
        }
        prefetchedAudio.removeAll()
        if isSpeaking && !isPaused {
            startReading(paragraphs: paragraphs, fromIndex: currentParagraphIndex)
        } else if isSpeaking {
            updateNowPlayingInfo()
        }
    }
    
    public func setSleepTimer(minutes: Int?) {
        if let mins = minutes, mins > 0 {
            setSleepTimerMode(.minutes(mins))
        } else {
            setSleepTimerMode(.off)
        }
    }

    public func setSleepTimerMode(_ mode: SleepTimerMode) {
        cancelSleepTimer()
        sleepTimerMode = mode
        switch mode {
        case .off:
            sleepTimerMinutes = nil
        case .endOfChapter:
            sleepTimerMinutes = nil
        case .minutes(let mins):
            guard mins > 0 else {
                sleepTimerMode = .off
                sleepTimerMinutes = nil
                return
            }
            sleepTimerMinutes = mins
            sleepDeadline = Date().addingTimeInterval(TimeInterval(mins * 60))
            let mainTimer = Timer(timeInterval: 15.0, repeats: true) { [weak self] timer in
                guard let self = self else { timer.invalidate(); return }
                DispatchQueue.main.async {
                    guard let deadline = self.sleepDeadline else {
                        timer.invalidate()
                        return
                    }
                    let remaining = deadline.timeIntervalSinceNow
                    if remaining <= 0 {
                        if self.isSpeaking || self.isSuspendedForTransition {
                            self.stop()
                        } else {
                            self.cancelSleepTimer()
                        }
                        return
                    }
                    let remainingMins = max(1, Int(ceil(remaining / 60.0)))
                    if self.sleepTimerMinutes != remainingMins {
                        self.sleepTimerMinutes = remainingMins
                    }
                    if remaining <= 35 && self.sleepFadeTimer == nil {
                        self.startSleepFadeTimer()
                    }
                }
            }
            RunLoop.main.add(mainTimer, forMode: .common)
            sleepTimer = mainTimer
            if mins * 60 <= 35 {
                startSleepFadeTimer()
            }
        }
    }

    private func startSleepFadeTimer() {
        sleepFadeTimer?.invalidate()
        let fadeTimer = Timer(timeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            DispatchQueue.main.async {
                guard let deadline = self.sleepDeadline else {
                    timer.invalidate()
                    return
                }
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 {
                    if self.isSpeaking || self.isSuspendedForTransition {
                        self.stop()
                    } else {
                        self.cancelSleepTimer()
                    }
                } else if !SpeechIntelligenceStore.shared.isFadeOutEnabledSnapshot() {
                    if let p = self.audioPlayer, p.volume < 0.99 { p.volume = 1.0 }
                } else if remaining <= 30 {
                    self.audioPlayer?.volume = SleepTimerMode.fadeOutVolume(remainingSeconds: remaining)
                }
            }
        }
        RunLoop.main.add(fadeTimer, forMode: .common)
        sleepFadeTimer = fadeTimer
    }
    
    private func cancelSleepTimer() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepFadeTimer?.invalidate()
        sleepFadeTimer = nil
        sleepDeadline = nil
        sleepTimerMinutes = nil
        sleepTimerMode = .off
        audioPlayer?.volume = 1.0
    }
    
    private func speakParagraph(at startIndex: Int) {
        guard isSpeaking else { return }
        checkpointListeningDuration()
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        audioPlayerToken = nil
        paragraphWorkID = UUID()
        let token = workToken()
        guard accepts(token) else { return }

        // Iteratively skip empty lines, decorative dividers, and short author filler lines without recursion
        var index = max(0, startIndex)
        var rawText = ""
        while index < paragraphs.count {
            let candidate = paragraphs[index]
                .replacingOccurrences(of: "　", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty && !SpeechIntelligenceStore.shared.shouldSkipParagraph(candidate) {
                rawText = candidate
                break
            }
            index += 1
        }

        guard index < paragraphs.count else {
            DispatchQueue.main.async {
                guard self.accepts(token), self.isSpeaking else { return }
                self.isLoadingAudio = false
                self.handleChapterFinished(token: token)
            }
            return
        }

        renewBackgroundTaskAssertion()
        startKeepAliveAudio()

        let bookTitle = currentBookTitle
        let isChapterHeader = (index == 0) && (rawText == currentChapterTitle || rawText.range(of: "^第[0-9零〇一二两三四五六七八九十百千万]+[章节回卷]", options: .regularExpression) != nil)
        // Plan roles & speaker labels on ORIGINAL rawText first so built-in heteronyms (长老->掌老, 煞气->杀气) never break elder/villain cues or character bindings
        let rawPlan = dialogueMemory.plan(
            paragraph: rawText,
            primaryVoice: selectedVoice,
            style: expressiveStyle,
            bookTitle: bookTitle,
            bindings: SpeechIntelligenceStore.shared.activeBindingsSnapshot(),
            isChapterHeader: isChapterHeader
        )
        let spokenText = SpeechIntelligenceStore.shared.applyPronunciation(rawText, bookTitle: bookTitle)
        let plannedTurns: [ExpressiveVoiceTurn] = rawPlan.turns.map { turn in
            let adjustedSegments = turn.segments.map { seg in
                ExpressiveProsodySegment(
                    text: SpeechIntelligenceStore.shared.applyPronunciation(seg.text, bookTitle: bookTitle),
                    role: seg.role,
                    emotion: seg.emotion,
                    pitchHz: seg.pitchHz,
                    rateDeltaPercent: seg.rateDeltaPercent,
                    volumeDeltaPercent: seg.volumeDeltaPercent,
                    pauseAfterMs: seg.pauseAfterMs
                )
            }
            return ExpressiveVoiceTurn(voice: turn.voice, segments: adjustedSegments)
        }
        let activeRevision = SpeechIntelligenceStore.shared.configRevisionSnapshot()
        if Thread.isMainThread {
            self.currentParagraphIndex = index
            self.activeSpeakerLabel = rawPlan.speakerLabel
        }
        DispatchQueue.main.async {
            guard self.accepts(token), self.isSpeaking else { return }
            self.currentParagraphIndex = index
            self.activeSpeakerLabel = rawPlan.speakerLabel
            self.updateNowPlayingInfo()
            if let callback = self.onParagraphChanged {
                callback(index)
            } else {
                self.saveDetachedProgress(paragraphIndex: index)
            }
        }
        guard usesSystemAudio else { return }
        
        let voice = selectedVoice
        let rate = speechRateMultiplier
        let style = expressiveStyle
        
        speakingTask?.cancel()
        speakingTask = Task {
            // 1. Check if already pre-synthesized in cache with matching intelligence config revision
            var mp3Data: Data? = await MainActor.run {
                guard self.accepts(token), !Task.isCancelled else { return nil }
                guard let cached = self.prefetchedAudio.removeValue(forKey: index),
                      cached.revision == activeRevision else { return nil }
                return cached.data
            }
            
            if mp3Data == nil {
                let mayStart = await MainActor.run {
                    guard self.accepts(token), self.isSpeaking, !Task.isCancelled else { return false }
                    self.isLoadingAudio = true
                    return true
                }
                guard mayStart else { return }
                let customConfig = SpeechIntelligenceStore.shared.customConfigSnapshot()
                switch customConfig.mode {
                case .localOnly:
                    // Strictly on-device AVSpeechSynthesizer; never transmit text to any remote endpoint.
                    mp3Data = nil
                case .openAICompatible, .legadoHttpTemplate:
                    // User-configured custom TTS: if it fails, fall back strictly to on-device voice (never silently forward to Microsoft).
                    let apiKey = SpeechIntelligenceStore.shared.loadCustomAPIKey(for: customConfig.mode)
                    mp3Data = try? await CustomHTTPTTSClient.shared.synthesize(
                        text: spokenText,
                        rateMultiplier: rate,
                        config: customConfig,
                        apiKey: apiKey
                    )
                case .disabled:
                    mp3Data = try? await EdgeNeuralTTS.shared.synthesize(
                        turns: plannedTurns,
                        rateMultiplier: rate,
                        fallbackText: spokenText,
                        fallbackVoice: voice
                    )
                }
                await MainActor.run {
                    guard self.accepts(token), !Task.isCancelled else { return }
                    self.isLoadingAudio = false
                }
            }
            
            guard !Task.isCancelled else { return }
            
            // Start prefetching the NEXT 2 paragraphs in the background using the exact same dialogue memory snapshot!
            let mayContinue = await MainActor.run {
                guard self.accepts(token), self.isSpeaking else { return false }
                self.triggerPrefetchQueue(startingAfter: index, voice: voice, rate: rate, style: style)
                return true
            }
            guard mayContinue else { return }
            
            if let data = mp3Data, data.count > 256 {
                await MainActor.run {
                    guard self.accepts(token), self.isSpeaking, !Task.isCancelled else { return }
                    if self.isPaused {
                        // Preserve synthesized audio so resuming plays this exact paragraph instantaneously
                        self.prefetchedAudio[index] = (revision: activeRevision, data: data)
                        return
                    }
                    self.configureAudioSession()
                    self.startKeepAliveAudio()
                    do {
                        let player = try AVAudioPlayer(data: data)
                        player.delegate = self
                        if let deadline = self.sleepDeadline,
                           SpeechIntelligenceStore.shared.isFadeOutEnabledSnapshot(),
                           deadline.timeIntervalSinceNow <= 30 {
                            player.volume = SleepTimerMode.fadeOutVolume(remainingSeconds: deadline.timeIntervalSinceNow)
                        } else {
                            player.volume = 1.0
                        }
                        player.prepareToPlay()
                        self.audioPlayer = player
                        self.audioPlayerToken = token
                        self.activeSpokenText = spokenText
                        if !player.play() {
                            self.activeSpokenText = nil
                            self.speakWithLocalEnhancedVoice(spokenText, rate: rate)
                        }
                    } catch {
                        self.activeSpokenText = nil
                        self.speakWithLocalEnhancedVoice(spokenText, rate: rate)
                    }
                }
            } else {
                // Offline fallback: use highest-quality local iOS Enhanced/Premium Siri voice
                await MainActor.run {
                    guard self.accepts(token), self.isSpeaking, !self.isPaused, !Task.isCancelled else { return }
                    self.configureAudioSession()
                    self.startKeepAliveAudio()
                    self.speakWithLocalEnhancedVoice(spokenText, rate: rate)
                }
            }
        }
    }
    
    private func triggerPrefetchQueue(startingAfter index: Int, voice: NeuralVoiceActor, rate: Float, style: SpeechExpressiveStyle) {
        let token = workToken()
        let revision = SpeechIntelligenceStore.shared.configRevisionSnapshot()
        let bindings = SpeechIntelligenceStore.shared.activeBindingsSnapshot()
        let customConfig = SpeechIntelligenceStore.shared.customConfigSnapshot()
        if customConfig.mode == .localOnly {
            prefetchTask?.cancel()
            prefetchTask = nil
            return
        }
        let bookTitle = currentBookTitle

        // Pre-plan the next 2 speakable paragraphs on a cloned dialogueMemory snapshot so
        // prefetched audio preserves character memory, custom voice bindings, and <break> pauses!
        let memoryClone = dialogueMemory.snapshot()
        var plannedJobs: [(idx: Int, spokenText: String, turns: [ExpressiveVoiceTurn])] = []
        var cursor = index + 1
        while cursor < paragraphs.count && plannedJobs.count < 2 {
            let raw = paragraphs[cursor]
                .replacingOccurrences(of: "　", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty && !SpeechIntelligenceStore.shared.shouldSkipParagraph(raw) {
                let rawPlan = memoryClone.plan(
                    paragraph: raw,
                    primaryVoice: voice,
                    style: style,
                    bookTitle: bookTitle,
                    bindings: bindings,
                    isChapterHeader: false
                )
                let spokenNext = SpeechIntelligenceStore.shared.applyPronunciation(raw, bookTitle: bookTitle)
                let adjustedTurns: [ExpressiveVoiceTurn] = rawPlan.turns.map { turn in
                    let segs = turn.segments.map { seg in
                        ExpressiveProsodySegment(
                            text: SpeechIntelligenceStore.shared.applyPronunciation(seg.text, bookTitle: bookTitle),
                            role: seg.role,
                            emotion: seg.emotion,
                            pitchHz: seg.pitchHz,
                            rateDeltaPercent: seg.rateDeltaPercent,
                            volumeDeltaPercent: seg.volumeDeltaPercent,
                            pauseAfterMs: seg.pauseAfterMs
                        )
                    }
                    return ExpressiveVoiceTurn(voice: turn.voice, segments: segs)
                }
                if prefetchedAudio[cursor]?.revision != revision {
                    plannedJobs.append((idx: cursor, spokenText: spokenNext, turns: adjustedTurns))
                }
            }
            cursor += 1
        }
        guard !plannedJobs.isEmpty else { return }
        
        prefetchTask?.cancel()
        prefetchTask = Task {
            for job in plannedJobs {
                guard !Task.isCancelled else { return }
                let mayContinue = await MainActor.run { self.accepts(token) && self.isSpeaking }
                guard mayContinue else { return }
                
                var data: Data? = nil
                switch customConfig.mode {
                case .localOnly:
                    data = nil
                case .openAICompatible, .legadoHttpTemplate:
                    let apiKey = SpeechIntelligenceStore.shared.loadCustomAPIKey(for: customConfig.mode)
                    data = try? await CustomHTTPTTSClient.shared.synthesize(
                        text: job.spokenText,
                        rateMultiplier: rate,
                        config: customConfig,
                        apiKey: apiKey
                    )
                case .disabled:
                    data = try? await EdgeNeuralTTS.shared.synthesize(
                        turns: job.turns,
                        rateMultiplier: rate,
                        fallbackText: job.spokenText,
                        fallbackVoice: voice
                    )
                }
                if let audioData = data, audioData.count > 256, !Task.isCancelled {
                    await MainActor.run {
                        guard self.accepts(token), self.isSpeaking, !Task.isCancelled else { return }
                        self.prefetchedAudio[job.idx] = (revision: revision, data: audioData)
                    }
                }
            }
        }
    }
    
    private func speakWithLocalEnhancedVoice(_ text: String, rate: Float) {
        // A failed online player must not later finish over the local fallback's utterance.
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        audioPlayerToken = nil
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.selectBestLocalChineseVoice()
        let emotion = expressiveStyle == .flat ? .neutral : NovelEmotionAnalyzer.detectEmotion(clause: text)
        let prosody = NovelEmotionAnalyzer.prosodySegment(text: text, role: .narration, emotion: emotion)
        let rateAdjust = 1.0 + Float(prosody.rateDeltaPercent) / 100.0
        let baseRate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, baseRate * rate * rateAdjust))
        utterance.pitchMultiplier = min(1.22, max(0.86, 1.03 + Float(prosody.pitchHz) * 0.015))
        if let deadline = sleepDeadline,
           SpeechIntelligenceStore.shared.isFadeOutEnabledSnapshot(),
           deadline.timeIntervalSinceNow <= 30 {
            utterance.volume = SleepTimerMode.fadeOutVolume(remainingSeconds: deadline.timeIntervalSinceNow)
        } else {
            utterance.volume = 1.0
        }
        utterance.postUtteranceDelay = 0.12
        activeUtterance = utterance
        utteranceToken = workToken()
        synthesizer.speak(utterance)
    }
    
    private static func selectBestLocalChineseVoice() -> AVSpeechSynthesisVoice? {
        let zhVoices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language == "zh-CN" || $0.language.hasPrefix("zh-Hans")
        }
        if let best = zhVoices.sorted(by: { $0.quality.rawValue > $1.quality.rawValue }).first {
            return best
        }
        return AVSpeechSynthesisVoice(language: "zh-CN")
    }
    
    /// Plays a brief one-sentence sample for `actor` without altering the active reading session or progress.
    /// Calling again with the currently auditioning actor stops the audition cleanly.
    public func auditionVoice(_ actor: NeuralVoiceActor) {
        if auditioningVoice == actor {
            stopAudition()
            return
        }
        stopAudition()
        if isSpeaking && !isPaused {
            _ = pauseByUser()
        }
        let token = UUID()
        auditionToken = token
        auditioningVoice = actor
        guard usesSystemAudio else { return }

        let sampleText = "云卷清风起，纸墨意悠长。欢迎收听\(actor.shortName)为您播讲。"
        let rate = speechRateMultiplier
        let customMode = SpeechIntelligenceStore.shared.customConfigSnapshot().mode
        auditionTask = Task { [weak self] in
            guard let self else { return }
            let audioData: Data?
            if customMode == .disabled {
                audioData = try? await EdgeNeuralTTS.shared.synthesize(
                    text: sampleText,
                    voice: actor,
                    rateMultiplier: rate,
                    style: .flat
                )
            } else {
                audioData = nil
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.auditionToken == token, self.auditioningVoice == actor else { return }
                self.configureAudioSession()
                if let data = audioData, !data.isEmpty {
                    do {
                        let player = try AVAudioPlayer(data: data)
                        player.delegate = self
                        player.volume = 1.0
                        player.prepareToPlay()
                        self.auditionPlayer = player
                        if player.play() {
                            return
                        }
                        self.auditionPlayer = nil
                    } catch {
                        self.auditionPlayer = nil
                    }
                }
                let synth = self.auditionSynthesizer ?? AVSpeechSynthesizer()
                synth.delegate = self
                self.auditionSynthesizer = synth
                let utterance = AVSpeechUtterance(string: sampleText)
                utterance.voice = Self.selectBestLocalChineseVoice()
                let baseRate = AVSpeechUtteranceDefaultSpeechRate * 0.96
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, baseRate * rate))
                utterance.volume = 1.0
                self.auditionUtterance = utterance
                synth.speak(utterance)
            }
        }
    }

    private func deactivateAudioSessionIfIdleAfterAudition() {
        #if os(iOS)
        if usesSystemAudio && !isSpeaking && !isSuspendedForTransition {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }

    public func stopAudition() {
        let hadAudition = auditioningVoice != nil || auditionPlayer != nil || auditionUtterance != nil || auditionTask != nil
        auditionToken = UUID()
        auditionTask?.cancel()
        auditionTask = nil
        auditionPlayer?.delegate = nil
        auditionPlayer?.stop()
        auditionPlayer = nil
        auditionUtterance = nil
        if let synth = auditionSynthesizer, synth.isSpeaking || synth.isPaused {
            synth.stopSpeaking(at: .immediate)
        }
        auditioningVoice = nil
        if hadAudition {
            deactivateAudioSessionIfIdleAfterAudition()
        }
    }

    // MARK: - AVAudioPlayerDelegate (Online Neural Audio Finished)
    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finish = { [weak self] in
            guard let self = self else { return }
            if player === self.auditionPlayer {
                self.auditionPlayer = nil
                self.auditioningVoice = nil
                self.deactivateAudioSessionIfIdleAfterAudition()
                return
            }
            guard player === self.audioPlayer else { return }
            let capturedToken = self.audioPlayerToken
            self.audioPlayer = nil
            self.audioPlayerToken = nil
            self.activeSpokenText = nil
            guard let token = capturedToken, self.accepts(token) else { return }
            guard !self.isStoppingManually, self.isSpeaking, !self.isPaused else { return }
            self.advanceToNextParagraphOrChapter()
        }
        if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
    }

    public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let handle = { [weak self] in
            guard let self = self else { return }
            if player === self.auditionPlayer {
                self.auditionPlayer = nil
                self.auditioningVoice = nil
                self.deactivateAudioSessionIfIdleAfterAudition()
                return
            }
            guard player === self.audioPlayer else { return }
            let capturedToken = self.audioPlayerToken
            let fallbackText = self.activeSpokenText
            self.audioPlayer = nil
            self.audioPlayerToken = nil
            self.activeSpokenText = nil
            guard let token = capturedToken, self.accepts(token), !self.isStoppingManually, self.isSpeaking, !self.isPaused else { return }
            if let fallbackText, !fallbackText.isEmpty {
                self.speakWithLocalEnhancedVoice(fallbackText, rate: self.speechRateMultiplier)
            } else {
                self.advanceToNextParagraphOrChapter()
            }
        }
        if Thread.isMainThread { handle() } else { DispatchQueue.main.async(execute: handle) }
    }
    
    // MARK: - AVSpeechSynthesizerDelegate (Offline Fallback Finished)
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finish = { [weak self] in
            guard let self = self else { return }
            if utterance === self.auditionUtterance {
                self.auditionUtterance = nil
                self.auditioningVoice = nil
                self.deactivateAudioSessionIfIdleAfterAudition()
                return
            }
            guard utterance === self.activeUtterance,
                  let token = self.utteranceToken, self.accepts(token) else { return }
            self.activeUtterance = nil
            self.utteranceToken = nil
            guard !self.isStoppingManually, self.isSpeaking, !self.isPaused else { return }
            self.advanceToNextParagraphOrChapter()
        }
        if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let finish = { [weak self] in
            guard let self = self else { return }
            if utterance === self.auditionUtterance {
                self.auditionUtterance = nil
                self.auditioningVoice = nil
                self.deactivateAudioSessionIfIdleAfterAudition()
            }
        }
        if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
    }
    
    private func advanceToNextParagraphOrChapter() {
        let token = workToken()
        guard accepts(token), isSpeaking else { return }
        renewBackgroundTaskAssertion()
        startKeepAliveAudio()
        let nextIndex = currentParagraphIndex + 1
        if nextIndex < paragraphs.count {
            speakParagraph(at: nextIndex)
        } else {
            DispatchQueue.main.async {
                self.handleChapterFinished(token: token)
            }
        }
    }
    
    // MARK: - In-Memory Silent WAV Generator (Guarantees Non-Stop Background Audio Session)
    private static func makeSilentWavData(durationSeconds: Int = 2, sampleRate: Int = 8000) -> Data {
        let numSamples = durationSeconds * sampleRate
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample / 8))
        let blockAlign = UInt16(numChannels * (bitsPerSample / 8))
        let dataSize = UInt32(numSamples * Int(blockAlign))
        let chunkSize = 36 + dataSize
        
        var data = Data()
        data.reserveCapacity(Int(44 + dataSize))
        
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        var cs = chunkSize.littleEndian
        withUnsafeBytes(of: &cs) { data.append(contentsOf: $0) }
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        var subchunk1Size = UInt32(16).littleEndian
        withUnsafeBytes(of: &subchunk1Size) { data.append(contentsOf: $0) }
        var audioFormat = UInt16(1).littleEndian // PCM = 1
        withUnsafeBytes(of: &audioFormat) { data.append(contentsOf: $0) }
        var channels = numChannels.littleEndian
        withUnsafeBytes(of: &channels) { data.append(contentsOf: $0) }
        var sr = UInt32(sampleRate).littleEndian
        withUnsafeBytes(of: &sr) { data.append(contentsOf: $0) }
        var br = byteRate.littleEndian
        withUnsafeBytes(of: &br) { data.append(contentsOf: $0) }
        var ba = blockAlign.littleEndian
        withUnsafeBytes(of: &ba) { data.append(contentsOf: $0) }
        var bps = bitsPerSample.littleEndian
        withUnsafeBytes(of: &bps) { data.append(contentsOf: $0) }
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        var ds = dataSize.littleEndian
        withUnsafeBytes(of: &ds) { data.append(contentsOf: $0) }
        data.append(Data(count: Int(dataSize)))
        return data
    }
}
