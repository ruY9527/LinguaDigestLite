//
//  TextTranslationViewModel.swift
//  LinguaDigestLite
//
//  Handles selected text translation independently from word lookup.
//

import Foundation

@MainActor
final class TextTranslationViewModel: ObservableObject {
    @Published var selectedText: String?
    @Published var showingNativeTranslation: Bool = false
    @Published var showingFallbackSheet: Bool = false
    @Published var clearSelectionRequestID: Int = 0

    let availableServices: [TranslationServiceType]

    private let translationService: TranslationService

    init(translationService: TranslationService = .shared) {
        self.translationService = translationService
        self.availableServices = translationService.availableTranslationServiceTypes()
    }

    func requestTranslation(for text: String, range: NSRange? = nil) {
        _ = range
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedText.count >= 2 else { return }

        selectedText = trimmedText

        if translationService.supportsNativeTranslationPresentation {
            showingNativeTranslation = true
        } else {
            showingFallbackSheet = true
        }
    }

    func translateWithService(_ serviceType: TranslationServiceType) {
        guard let selectedText, !selectedText.isEmpty else { return }
        translationService.translate(text: selectedText, serviceType: serviceType)
    }

    func close() {
        showingNativeTranslation = false
        showingFallbackSheet = false
        selectedText = nil
        clearSelectionRequestID += 1
    }
}
