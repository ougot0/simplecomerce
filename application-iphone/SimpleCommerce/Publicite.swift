import UIKit
import GoogleMobileAds
import UserMessagingPlatform

/// Bandeau publicitaire (Google AdMob) en bas de l'application.
/// C'est le portail qui décide, page par page, s'il s'affiche (balise <meta name="sc-pub" content="1">) :
/// seulement pour les comptes qui ne paient pas d'abonnement, jamais pour les abonnés ni pour l'administrateur.
/// Avant la première publicité, Google demande le consentement (RGPD) quand la loi l'exige.
/// Aucun suivi publicitaire entre applications : l'application ne demande pas l'autorisation de suivi d'Apple.
final class Publicite: NSObject, GADBannerViewDelegate {
    let bandeau = GADBannerView(adSize: GADAdSizeBanner)
    /// Appelé quand le bandeau doit apparaître (true) ou disparaître (false).
    var changement: ((Bool) -> Void)?

    private var voulu = false
    private var recu = false
    private var enCours = false

    /// Identifiant du bandeau AdMob ; vide tant qu'aucun vrai identifiant n'est donné (pas de publicité).
    private static var identifiant: String {
        (Bundle.main.object(forInfoDictionaryKey: "SCBanniereAdMob") as? String ?? "").trimmingCharacters(in: .whitespaces)
    }

    func preparer(dans ecran: UIViewController) {
        bandeau.rootViewController = ecran
        bandeau.delegate = self
        bandeau.isHidden = true
    }

    /// La page affichée dit si ce compte voit la publicité.
    func afficher(_ oui: Bool, depuis ecran: UIViewController) {
        voulu = oui && !Self.identifiant.isEmpty
        guard voulu else { return changement?(false) ?? () }
        if recu { return changement?(true) ?? () }
        demarrer(depuis: ecran)
    }

    private func demarrer(depuis ecran: UIViewController) {
        guard !enCours else { return }
        enCours = true
        UMPConsentInformation.sharedInstance.requestConsentInfoUpdate(with: UMPRequestParameters()) { [weak self, weak ecran] _ in
            guard let self, let ecran else { return }
            UMPConsentForm.loadAndPresentIfRequired(from: ecran) { [weak self] _ in
                guard let self else { return }
                guard UMPConsentInformation.sharedInstance.canRequestAds else {
                    self.enCours = false // consentement refusé ou pas encore donné : pas de publicité
                    return
                }
                GADMobileAds.sharedInstance().start { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.bandeau.adUnitID = Self.identifiant
                        self.bandeau.load(GADRequest())
                    }
                }
            }
        }
    }

    func bannerViewDidReceiveAd(_ bannerView: GADBannerView) {
        recu = true
        changement?(voulu)
    }

    func bannerView(_ bannerView: GADBannerView, didFailToReceiveAdWithError error: Error) {
        changement?(false)
        enCours = false
    }
}
