import Foundation
import JanusCore
import NaturalLanguage
import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// One translation Rewrite asked for. A new id re-runs the same language pair.
struct RewriteTranslationRequest: Equatable {
    var id = UUID()
    var text: String
    var sourceLanguage: String
    var targetLanguage: String
    /// Text the translator must leave alone (names, URLs, placeholders, glossary terms).
    var protectedTexts: [String]
}

/// Apple Translation for Rewrite: installed languages only, on device, macOS 15 or later.
enum RewriteTranslationService {
    /// "Spanish" for `es`.
    static func languageName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier)
            ?? Locale.current.localizedString(forLanguageCode: identifier)
            ?? identifier
    }

    /// The dominant language of `text`, as a BCP 47 identifier.
    static func detectedLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }

    /// Nil when `source` → `target` can translate right now; otherwise why not.
    static func readiness(source: String, target: String) async -> String? {
        #if canImport(Translation)
        guard #available(macOS 15.0, *) else {
            return "Translation requires macOS 15 or later."
        }
        let sourceLanguage = Locale.Language(identifier: source)
        let targetLanguage = Locale.Language(identifier: target)
        if sourceLanguage.languageCode == targetLanguage.languageCode {
            return "The selection is already in \(languageName(target))."
        }
        let status = await LanguageAvailability().status(from: sourceLanguage, to: targetLanguage)
        switch status {
        case .installed:
            return nil
        case .supported:
            return "\(languageName(source)) → \(languageName(target)) isn’t installed. Add it in System Settings → General → Language & Region → Translation Languages."
        case .unsupported:
            return "Apple Translation can’t translate \(languageName(source)) to \(languageName(target))."
        @unknown default:
            return "Apple Translation is unavailable."
        }
        #else
        return "Apple Translation is unavailable in this build."
        #endif
    }
}

extension View {
    /// Runs `request` with Apple Translation and reports the translated text.
    @ViewBuilder
    func rewriteTranslationHost(
        request: RewriteTranslationRequest?,
        onResult: @escaping @MainActor (RewriteTranslationRequest, Result<String, RewriteTranslationFailure>) -> Void
    ) -> some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            modifier(RewriteTranslationHost(request: request, onResult: onResult))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

struct RewriteTranslationFailure: Error, Equatable {
    var message: String
}

#if canImport(Translation)
@available(macOS 15.0, *)
private struct RewriteTranslationHost: ViewModifier {
    var request: RewriteTranslationRequest?
    var onResult: @MainActor (RewriteTranslationRequest, Result<String, RewriteTranslationFailure>) -> Void
    @State private var configuration: TranslationSession.Configuration?
    @State private var pending: RewriteTranslationRequest?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                guard let request = pending else { return }
                // The session lives only for this task; Translation isn't annotated for
                // Sendable yet, so hand it to the nonisolated call explicitly.
                nonisolated(unsafe) let translationSession = session
                let result = await Self.translate(request, with: translationSession)
                onResult(request, result)
            }
            .onChange(of: request) { _, newValue in
                pending = newValue
                guard let newValue else { return }
                let source = Locale.Language(identifier: newValue.sourceLanguage)
                let target = Locale.Language(identifier: newValue.targetLanguage)
                if var current = configuration, current.source == source, current.target == target {
                    current.invalidate()
                    configuration = current
                } else {
                    configuration = TranslationSession.Configuration(source: source, target: target)
                }
            }
    }

    private nonisolated static func translate(_ request: RewriteTranslationRequest, with session: TranslationSession) async -> Result<String, RewriteTranslationFailure> {
        do {
            if #available(macOS 26.4, *) {
                // Protected spans are marked so the translator skips them.
                var attributed = AttributedString(request.text)
                for protected in request.protectedTexts where !protected.isEmpty {
                    var searchStart = attributed.startIndex
                    while searchStart < attributed.endIndex,
                          let range = attributed[searchStart...].range(of: protected) {
                        attributed[range].translation.skipsTranslation = true
                        searchStart = range.upperBound
                    }
                }
                let response = try await session.translate(attributed)
                return .success(response.targetText)
            }
            let response = try await session.translate(request.text)
            return .success(response.targetText)
        } catch is CancellationError {
            return .failure(RewriteTranslationFailure(message: "Canceled."))
        } catch {
            return .failure(RewriteTranslationFailure(message: "Apple Translation couldn’t translate this selection."))
        }
    }
}
#endif
