//
//  TranslationService.swift
//  LinguaDigestLite
//
//  系统翻译服务 - 支持句子翻译
//

import Foundation
import UIKit

/// 翻译服务类型
enum TranslationServiceType: String, CaseIterable {
    case system
    case google
    case baidu
    case deepL

    var displayName: String {
        switch self {
        case .system: return L("translation.system")
        case .google: return L("translation.google")
        case .baidu: return L("translation.baidu")
        case .deepL: return L("translation.deepl")
        }
    }
}

/// 系统翻译服务
class TranslationService: NSObject {
    static let shared = TranslationService()
    
    /// 翻译错误类型
    enum TranslationError: LocalizedError {
        case translationUnavailable
        case textTooShort
        case networkError
        case unknownError
        
        var errorDescription: String? {
            switch self {
            case .translationUnavailable:
                return L("error.translationUnavailable")
            case .textTooShort:
                return L("error.textTooShort")
            case .networkError:
                return L("error.translationNetwork")
            case .unknownError:
                return L("error.translationFailed")
            }
        }
    }
    
    private override init() {
        super.init()
    }
    
    // MARK: - 系统翻译
    
    /// P1-09: 严格百分号编码字符集。.urlQueryAllowed 不会编码 & + # =，
    /// 句子含这些字符时第三方翻译 URL 会被截断；此处仅保留 RFC 3986 unreserved 字符。
    private static let strictEncoding: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    /// 使用系统翻译
    /// iOS 17.4+ 的原生 app 内翻译弹窗由 ReaderView 的 translationPresentation 处理；
    /// 这里作为网页兜底入口，直接打开 Google 翻译（x-translate:// 在 iOS 上不可用，已移除）。
    func translateWithSystemApp(text: String) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedText.count >= 2 else { return }
        openGoogleTranslate(text: trimmedText)
    }
    
    /// 打开 Google 翻译
    /// P1-09: 用 URLComponents + URLQueryItem，让系统对 & + # = 等字符正确编码。
    func openGoogleTranslate(text: String) {
        guard var components = URLComponents(string: "https://translate.google.com/") else { return }
        components.queryItems = [
            URLQueryItem(name: "sl", value: "en"),
            URLQueryItem(name: "tl", value: "zh-CN"),
            URLQueryItem(name: "text", value: text)
        ]
        guard let url = components.url else { return }
        UIApplication.shared.open(url)
    }
    
    /// 打开百度翻译（备选）
    /// P1-09: hash 路径段使用严格百分号编码，避免 R&D / C++ / #1 / 100% 被截断。
    func openBaiduTranslate(text: String) {
        let encodedText = text.addingPercentEncoding(withAllowedCharacters: Self.strictEncoding) ?? text
        let baiduTranslateURL = "https://fanyi.baidu.com/#en/zh/\(encodedText)"
        guard let url = URL(string: baiduTranslateURL) else { return }
        UIApplication.shared.open(url)
    }
    
    /// 打开 DeepL 翻译（备选）
    /// P1-09: hash 路径段使用严格百分号编码。
    func openDeepLTranslate(text: String) {
        let encodedText = text.addingPercentEncoding(withAllowedCharacters: Self.strictEncoding) ?? text
        let deepLURL = "https://www.deepl.com/translator#en/zh/\(encodedText)"
        guard let url = URL(string: deepLURL) else { return }
        UIApplication.shared.open(url)
    }
    
    /// 根据类型翻译
    func translate(text: String, serviceType: TranslationServiceType) {
        switch serviceType {
        case .system:
            translateWithSystemApp(text: text)
        case .google:
            openGoogleTranslate(text: text)
        case .baidu:
            openBaiduTranslate(text: text)
        case .deepL:
            openDeepLTranslate(text: text)
        }
    }
    
    // MARK: - 内置简易翻译（用于快速预览）
    
    /// 内置简易翻译（仅用于句子快速预览，非完整翻译）
    /// 使用 iOS Translation framework 翻译句子，不可用时返回 nil
    func quickTranslateSentence(_ sentence: String) -> String? {
        // iOS 17.4+ 支持 app 内 Translation framework
        if #available(iOS 17.4, *) {
            // Translation framework 需要异步调用，此处返回 nil
            // 用户可通过"翻译句子"按钮获取翻译
            return nil
        }
        return nil
    }
    
    // MARK: - 检测翻译可用性
    
    /// 检查系统翻译是否可用
    func isSystemTranslationAvailable() -> Bool {
        if #available(iOS 15.0, *) {
            return true
        }
        return false
    }

    /// iOS 17.4+ 支持 app 内系统翻译弹窗。
    var supportsNativeTranslationPresentation: Bool {
        if #available(iOS 17.4, *) {
            return true
        }
        return false
    }
    
    /// 获取可用的翻译服务列表
    func availableTranslationServiceTypes() -> [TranslationServiceType] {
        var services: [TranslationServiceType] = []
        
        // 系统翻译（优先）
        if isSystemTranslationAvailable() {
            services.append(.system)
        }
        
        // 第三方翻译服务
        services.append(contentsOf: [.google, .baidu, .deepL])
        
        return services
    }
}
