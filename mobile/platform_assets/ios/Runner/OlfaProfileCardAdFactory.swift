// Copy to ios/Runner/OlfaProfileCardAdFactory.swift and register it in AppDelegate
// (see platform_assets/README.md → "Ads look like a profile card").
//
// Lays a Google native ad out exactly like an Meetedia profile card in Explore: media
// full-bleed (aspect fill), a dark bottom scrim (as on profile photos), the "Ad"
// capsule where "Active today" sits, icon + headline where the name is, the
// advertiser/body line, and the burgundy call-to-action — text kept clear of
// Explore's action column (customOptions["actionsInset"], points). Every asset is
// registered with the NativeAdView; AdChoices is placed by the SDK.
import GoogleMobileAds
import google_mobile_ads
import UIKit

final class OlfaProfileCardAdFactory: NSObject, FLTNativeAdFactory {
  private let burgundy = UIColor(red: 0x8B / 255, green: 0x0D / 255, blue: 0x2B / 255, alpha: 1)
  private let ink = UIColor(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255, alpha: 1)
  private let gray = UIColor(red: 0xE9 / 255, green: 0xE9 / 255, blue: 0xE9 / 255, alpha: 1)

  func createNativeAd(_ nativeAd: NativeAd, customOptions: [AnyHashable: Any]? = nil) -> NativeAdView? {
    let lang = customOptions?["lang"] as? String ?? "en"
    let rtl = customOptions?["rtl"] as? Bool ?? (lang == "ar")
    let inset = CGFloat((customOptions?["actionsInset"] as? NSNumber)?.doubleValue ?? 70)
    let radius = CGFloat((customOptions?["cornerRadius"] as? NSNumber)?.doubleValue ?? 26)
    let fontName = lang == "ar" ? "Rubik" : "Montserrat"
    func font(_ size: CGFloat, bold: Bool) -> UIFont {
      UIFont(name: "\(fontName)-\(bold ? "Bold" : "Regular")", size: size) ?? .systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    let adView = NativeAdView()
    adView.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
    adView.backgroundColor = gray
    adView.layer.cornerRadius = radius
    adView.clipsToBounds = true

    // 1 · media
    let media = MediaView()
    media.contentMode = .scaleAspectFill
    media.clipsToBounds = true
    // 2 · scrim
    let scrim = GradientView(colors: [ink.withAlphaComponent(0), ink.withAlphaComponent(0.72)])
    // 3 · "Ad" capsule
    let badge = PaddedLabel()
    badge.text = lang == "ar" ? "إعلان" : (lang == "fr" ? "Annonce" : (lang == "es" ? "Anuncio" : "Ad"))
    badge.font = font(12, bold: true)
    badge.textColor = .white
    badge.backgroundColor = ink.withAlphaComponent(0.55)
    badge.layer.cornerRadius = 12
    badge.layer.borderWidth = 1
    badge.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
    badge.clipsToBounds = true
    // 4 · details
    let icon = UIImageView()
    icon.contentMode = .scaleAspectFill
    icon.layer.cornerRadius = 12
    icon.clipsToBounds = true
    icon.backgroundColor = .white
    let headline = UILabel()
    headline.font = font(22, bold: true)
    headline.textColor = .white
    headline.numberOfLines = 2
    let advertiser = UILabel()
    advertiser.font = font(13, bold: false)
    advertiser.textColor = UIColor.white.withAlphaComponent(0.9)
    let body = UILabel()
    body.font = font(13, bold: false)
    body.textColor = UIColor.white.withAlphaComponent(0.85)
    body.numberOfLines = 2
    let cta = UIButton(type: .custom)
    cta.backgroundColor = burgundy
    cta.layer.cornerRadius = 14
    cta.titleLabel?.font = font(15, bold: true)
    cta.setTitleColor(.white, for: .normal)
    cta.isUserInteractionEnabled = false // the SDK handles the tap on the registered view

    let title = UIStackView(arrangedSubviews: [icon, headline])
    title.axis = .horizontal
    title.spacing = 10
    title.alignment = .center
    let info = UIStackView(arrangedSubviews: [title, advertiser, body, cta])
    info.axis = .vertical
    info.spacing = 4
    info.setCustomSpacing(12, after: body)
    for v in [media, scrim, badge, info] as [UIView] {
      v.translatesAutoresizingMaskIntoConstraints = false
      adView.addSubview(v)
    }
    for v in [icon, cta] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
    NSLayoutConstraint.activate([
      media.topAnchor.constraint(equalTo: adView.topAnchor),
      media.bottomAnchor.constraint(equalTo: adView.bottomAnchor),
      media.leadingAnchor.constraint(equalTo: adView.leadingAnchor),
      media.trailingAnchor.constraint(equalTo: adView.trailingAnchor),
      scrim.leadingAnchor.constraint(equalTo: adView.leadingAnchor),
      scrim.trailingAnchor.constraint(equalTo: adView.trailingAnchor),
      scrim.bottomAnchor.constraint(equalTo: adView.bottomAnchor),
      scrim.heightAnchor.constraint(equalToConstant: 260),
      badge.topAnchor.constraint(equalTo: adView.topAnchor, constant: 22),
      badge.leadingAnchor.constraint(equalTo: adView.leadingAnchor, constant: 14),
      icon.widthAnchor.constraint(equalToConstant: 36),
      icon.heightAnchor.constraint(equalToConstant: 36),
      cta.heightAnchor.constraint(equalToConstant: 44),
      info.leadingAnchor.constraint(equalTo: adView.leadingAnchor, constant: 18 + inset),
      info.trailingAnchor.constraint(equalTo: adView.trailingAnchor, constant: -18),
      info.bottomAnchor.constraint(equalTo: adView.bottomAnchor, constant: -18),
    ])

    // assets → views (hidden when the ad has none)
    headline.text = nativeAd.headline
    icon.image = nativeAd.icon?.image
    icon.isHidden = nativeAd.icon == nil
    advertiser.text = nativeAd.advertiser ?? nativeAd.store
    advertiser.isHidden = (advertiser.text ?? "").isEmpty
    body.text = nativeAd.body
    body.isHidden = (nativeAd.body ?? "").isEmpty
    cta.setTitle(nativeAd.callToAction, for: .normal)
    cta.isHidden = (nativeAd.callToAction ?? "").isEmpty
    adView.mediaView = media
    adView.headlineView = headline
    adView.iconView = icon
    adView.advertiserView = advertiser
    adView.bodyView = body
    adView.callToActionView = cta
    adView.nativeAd = nativeAd
    return adView
  }
}

/// Vertical gradient used only for the bottom scrim.
private final class GradientView: UIView {
  override class var layerClass: AnyClass { CAGradientLayer.self }
  init(colors: [UIColor]) {
    super.init(frame: .zero)
    (layer as? CAGradientLayer)?.colors = colors.map(\.cgColor)
    isUserInteractionEnabled = false
  }
  required init?(coder: NSCoder) { nil }
}

/// A label with capsule padding.
private final class PaddedLabel: UILabel {
  private let insets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
  override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
  override var intrinsicContentSize: CGSize {
    let s = super.intrinsicContentSize
    return CGSize(width: s.width + insets.left + insets.right, height: s.height + insets.top + insets.bottom)
  }
}
