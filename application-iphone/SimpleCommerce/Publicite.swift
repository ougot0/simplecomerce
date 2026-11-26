import UIKit
import AppTrackingTransparency
import GoogleMobileAds
import UserMessagingPlatform

/// Publicités Google AdMob, seulement pour les comptes qui ne paient pas d'abonnement.
/// C'est le portail qui décide, page par page, avec la balise <meta name="sc-pub" content="…"> :
///   0 = aucune publicité ; 1 = bandeau en bas ; 2 = bandeau, et une publicité plein écran est permise sur cette page
///   (pages de consultation seulement : jamais pendant qu'on écrit, qu'on publie ou qu'on se connecte).
/// La publicité plein écran s'affiche au plus une fois toutes les 5 minutes, et jamais dans les 2 premières minutes.
/// Avant la première publicité : accord RGPD (Google), puis « Autoriser le suivi ? » (Apple) pour des publicités
/// personnalisées, mieux payées. Si la personne refuse, les publicités restent, simplement moins bien payées.
final class Publicite: NSObject, GADBannerViewDelegate, GADFullScreenContentDelegate {
    let bandeau = GADBannerView()
    /// Appelé quand le bandeau doit apparaître (true) ou disparaître (false).
    var changement: ((Bool) -> Void)?

    private static let intervallePleinEcran: TimeInterval = 5 * 60
    private static let attenteAuDemarrage: TimeInterval = 2 * 60

    private var voulu = false
    private var recu = false
    private var pret = false
    private var enCours = false
    private var largeur: CGFloat = 0
    private var pleinEcran: GADInterstitialAd?
    private var chargementPleinEcran = false
    private let ouverture = Date()
    private var dernierPleinEcran = Date.distantPast

    private static func identifiant(_ cle: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: cle) as? String ?? "").trimmingCharacters(in: .whitespaces)
    }
    private static var idBandeau: String { identifiant("SCBanniereAdMob") }
    private static var idPleinEcran: String { identifiant("SCPleinEcranAdMob") }

    func preparer(dans ecran: UIViewController) {
        bandeau.rootViewController = ecran
        bandeau.delegate = self
        bandeau.isHidden = true
    }

    /// Hauteur du bandeau pour la largeur de l'écran (bandeau « adaptatif » : toute la largeur, mieux payé).
    func taille(pour largeurEcran: CGFloat) -> CGSize {
        GADCurrentOrientationAnchoredAdaptiveBannerAdSizeWithWidth(largeurEcran).size
    }

    /// La page affichée dit ce que ce compte voit (0, 1 ou 2), voir plus haut.
    func afficher(niveau: Int, largeurEcran: CGFloat, depuis ecran: UIViewController) {
        voulu = niveau >= 1 && !Self.idBandeau.isEmpty
        guard voulu else { return changement?(false) ?? () }
        if pret {
            if abs(largeurEcran - largeur) > 1 { chargerBandeau(largeurEcran) }
            if recu { changement?(true) }
            if niveau >= 2 { montrerPleinEcranSiPossible(depuis: ecran) }
            return
        }
        demarrer(largeurEcran: largeurEcran, depuis: ecran)
    }

    // MARK: - Accord RGPD, autorisation de suivi, démarrage

    private func demarrer(largeurEcran: CGFloat, depuis ecran: UIViewController) {
        guard !enCours else { return }
        enCours = true
        UMPConsentInformation.sharedInstance.requestConsentInfoUpdate(with: UMPRequestParameters()) { [weak self, weak ecran] _ in
            guard let self, let ecran else { return }
            UMPConsentForm.loadAndPresentIfRequired(from: ecran) { [weak self] _ in
                guard let self else { return }
                guard UMPConsentInformation.sharedInstance.canRequestAds else {
                    self.enCours = false // accord pas encore donné : pas de publicité pour l'instant
                    return
                }
                self.demanderSuivi {
                    GADMobileAds.sharedInstance().start { [weak self] _ in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.pret = true
                            self.enCours = false
                            self.chargerBandeau(largeurEcran)
                            self.chargerPleinEcran()
                        }
                    }
                }
            }
        }
    }

    /// « Autoriser le suivi ? » d'Apple, une seule fois (iOS ne repose jamais la question).
    private func demanderSuivi(_ ensuite: @escaping () -> Void) {
        guard #available(iOS 14.5, *), ATTrackingManager.trackingAuthorizationStatus == .notDetermined else { return ensuite() }
        // iOS n'affiche la question que si l'application est au premier plan : petit délai après la fenêtre RGPD.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            ATTrackingManager.requestTrackingAuthorization { _ in DispatchQueue.main.async(execute: ensuite) }
        }
    }

    // MARK: - Bandeau

    private func chargerBandeau(_ largeurEcran: CGFloat) {
        largeur = largeurEcran
        bandeau.adUnitID = Self.idBandeau
        bandeau.adSize = GADCurrentOrientationAnchoredAdaptiveBannerAdSizeWithWidth(largeurEcran)
        bandeau.load(GADRequest())
    }

    func bannerViewDidReceiveAd(_ bannerView: GADBannerView) {
        recu = true
        changement?(voulu)
    }

    func bannerView(_ bannerView: GADBannerView, didFailToReceiveAdWithError error: Error) {
        if !recu { changement?(false) }
    }

    // MARK: - Publicité plein écran

    private func chargerPleinEcran() {
        guard !Self.idPleinEcran.isEmpty, pleinEcran == nil, !chargementPleinEcran else { return }
        chargementPleinEcran = true
        GADInterstitialAd.load(withAdUnitID: Self.idPleinEcran, request: GADRequest()) { [weak self] pub, _ in
            guard let self else { return }
            self.chargementPleinEcran = false
            self.pleinEcran = pub
            pub?.fullScreenContentDelegate = self
        }
    }

    private func montrerPleinEcranSiPossible(depuis ecran: UIViewController) {
        let maintenant = Date()
        guard maintenant.timeIntervalSince(ouverture) >= Self.attenteAuDemarrage,
              maintenant.timeIntervalSince(dernierPleinEcran) >= Self.intervallePleinEcran,
              ecran.presentedViewController == nil else { return }
        guard let pub = pleinEcran else { return chargerPleinEcran() }
        dernierPleinEcran = maintenant
        pleinEcran = nil
        pub.present(fromRootViewController: ecran)
    }

    func adDidDismissFullScreenContent(_ ad: GADFullScreenPresentingAd) {
        chargerPleinEcran() // la suivante est prête pour dans 5 minutes
    }

    func ad(_ ad: GADFullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        chargerPleinEcran()
    }
}
