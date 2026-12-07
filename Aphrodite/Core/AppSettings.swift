import Foundation
import SwiftUI

/// App-wide preferences, persisted locally (not sensitive, so UserDefaults is fine).
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var strictOfflineMode: Bool { didSet { d.set(strictOfflineMode, forKey: "strictOfflineMode") } }
    @Published var faceIDLock: Bool { didSet { d.set(faceIDLock, forKey: "faceIDLock") } }
    @Published var performanceMode: PerformanceMode { didSet { d.set(performanceMode.rawValue, forKey: "performanceMode") } }
    @Published var adaptiveQuality: Bool { didSet { d.set(adaptiveQuality, forKey: "adaptiveQuality") } }
    @Published var autoDisclosure: Bool { didSet { d.set(autoDisclosure, forKey: "autoDisclosure") } }
    @Published var saveCapturesToPhotos: Bool { didSet { d.set(saveCapturesToPhotos, forKey: "saveCapturesToPhotos") } }
    @Published var searchEngine: String { didSet { d.set(searchEngine, forKey: "searchEngine") } }
    @Published var homePage: String { didSet { d.set(homePage, forKey: "homePage") } }
    @Published var showSMSPreviews: Bool { didSet { d.set(showSMSPreviews, forKey: "showSMSPreviews") } }
    @Published var showCodesOnLockScreen: Bool { didSet { d.set(showCodesOnLockScreen, forKey: "showCodesOnLockScreen") } }
    @Published var developerTestMode: Bool { didSet { d.set(developerTestMode, forKey: "developerTestMode") } }
    @Published var mirrorPhotoReal: Bool { didSet { d.set(mirrorPhotoReal, forKey: "mirrorPhotoReal") } }
    @Published var mirrorPhotoRealHair: Bool { didSet { d.set(mirrorPhotoRealHair, forKey: "mirrorPhotoRealHair") } }
    @Published var mirrorKeepRealEyes: Bool { didSet { d.set(mirrorKeepRealEyes, forKey: "mirrorKeepRealEyes") } }
    @Published var hasOnboarded: Bool { didSet { d.set(hasOnboarded, forKey: "hasOnboarded") } }

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            "adaptiveQuality": true, "autoDisclosure": true, "saveCapturesToPhotos": false,
            "searchEngine": "https://duckduckgo.com/?q=", "homePage": "aphrodite:home",
            "performanceMode": PerformanceMode.balanced.rawValue,
            "mirrorPhotoReal": true, "mirrorKeepRealEyes": true
        ])
        mirrorPhotoReal = defaults.bool(forKey: "mirrorPhotoReal")
        mirrorPhotoRealHair = defaults.bool(forKey: "mirrorPhotoRealHair")
        mirrorKeepRealEyes = defaults.bool(forKey: "mirrorKeepRealEyes")
        strictOfflineMode = defaults.bool(forKey: "strictOfflineMode")
        faceIDLock = defaults.bool(forKey: "faceIDLock")
        performanceMode = PerformanceMode(rawValue: defaults.string(forKey: "performanceMode") ?? "") ?? .balanced
        adaptiveQuality = defaults.bool(forKey: "adaptiveQuality")
        autoDisclosure = defaults.bool(forKey: "autoDisclosure")
        saveCapturesToPhotos = defaults.bool(forKey: "saveCapturesToPhotos")
        searchEngine = defaults.string(forKey: "searchEngine") ?? "https://duckduckgo.com/?q="
        homePage = defaults.string(forKey: "homePage") ?? "aphrodite:home"
        showSMSPreviews = defaults.bool(forKey: "showSMSPreviews")
        showCodesOnLockScreen = defaults.bool(forKey: "showCodesOnLockScreen")
        developerTestMode = defaults.bool(forKey: "developerTestMode")
        hasOnboarded = defaults.bool(forKey: "hasOnboarded")
    }

    func resetAll() {
        if let id = Bundle.main.bundleIdentifier { d.removePersistentDomain(forName: id) }
    }
}
