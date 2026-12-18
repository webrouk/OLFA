// Copy to android/app/src/main/kotlin/<your package>/OlfaProfileCardAdFactory.kt
// and register it in MainActivity (see platform_assets/README.md → "Ads look like a profile card").
//
// Lays a Google native ad out exactly like an Meetedia profile card in Explore:
// the ad's media full-bleed (centre-crop), a dark scrim at the bottom (the one
// gradient the identity allows, as on profile photos), the "Ad" capsule where
// "Active today" sits, the advertiser icon + headline where the name is, the
// advertiser/body line under it, and the call-to-action in black. Text keeps
// clear of Explore's action column (customOptions["actionsInset"], dp).
// Every asset is registered with the NativeAdView, so clicks and impressions
// are measured by the SDK; AdChoices is placed by the SDK (top corner).
package app.olfa

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.google.android.gms.ads.nativead.MediaView
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdView
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class OlfaProfileCardAdFactory(private val context: Context) : GoogleMobileAdsPlugin.NativeAdFactory {
    private val accent = Color.parseColor("#000000")
    private val black = Color.parseColor("#000000")
    private val gray = Color.parseColor("#EFEFEF")

    private fun dp(v: Number) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), context.resources.displayMetrics).toInt()

    override fun createNativeAd(nativeAd: NativeAd, customOptions: MutableMap<String, Any>?): NativeAdView {
        val lang = customOptions?.get("lang") as? String ?: "en"
        val rtl = customOptions?.get("rtl") as? Boolean ?: (lang == "ar")
        val inset = (customOptions?.get("actionsInset") as? Number)?.toInt() ?: 70
        val radius = (customOptions?.get("cornerRadius") as? Number)?.toFloat() ?: 26f
        val font = if (lang == "ar") "rubik" else "montserrat"

        val adView = NativeAdView(context).apply {
            layoutDirection = if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
            background = GradientDrawable().apply { setColor(gray); cornerRadius = dp(radius).toFloat() }
            clipToOutline = true
        }
        val root = FrameLayout(context)
        adView.addView(root, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))

        // 1 · media, full-bleed like the profile photo
        val media = MediaView(context).apply { setImageScaleType(ImageView.ScaleType.CENTER_CROP) }
        root.addView(media, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        adView.mediaView = media

        // 2 · bottom scrim (same as the profile card's photo scrim)
        val scrim = View(context).apply {
            background = GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, intArrayOf(Color.argb(184, 26, 26, 26), Color.argb(0, 26, 26, 26)))
        }
        root.addView(scrim, FrameLayout.LayoutParams(MATCH_PARENT, dp(260), Gravity.BOTTOM))

        // 3 · "Ad" capsule where "Active today" sits (top, reading-start side)
        val badge = TextView(context).apply {
            text = when (lang) { "ar" -> "إعلان"; "fr" -> "Annonce"; "es" -> "Anuncio"; else -> "Ad" }
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = Typeface.create(font, Typeface.BOLD)
            setPadding(dp(10), dp(5), dp(10), dp(5))
            background = GradientDrawable().apply { setColor(Color.argb(140, 26, 26, 26)); cornerRadius = dp(999).toFloat(); setStroke(dp(1), Color.argb(46, 255, 255, 255)) }
        }
        root.addView(badge, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.TOP or Gravity.START).apply { setMargins(dp(14), dp(22), dp(14), 0) })

        // 4 · details where the name / location / chips are, clear of the action column
        val info = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.START }
        val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val icon = ImageView(context).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = GradientDrawable().apply { setColor(Color.WHITE); cornerRadius = dp(12).toFloat() }
            clipToOutline = true
        }
        row.addView(icon, LinearLayout.LayoutParams(dp(36), dp(36)).apply { marginEnd = dp(10) })
        val headline = TextView(context).apply {
            setTextColor(Color.WHITE); setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f); typeface = Typeface.create(font, Typeface.BOLD)
            maxLines = 2; ellipsize = TextUtils.TruncateAt.END
        }
        row.addView(headline, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        info.addView(row)
        val advertiser = TextView(context).apply {
            setTextColor(Color.argb(230, 255, 255, 255)); setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f); typeface = Typeface.create(font, Typeface.NORMAL)
            maxLines = 1; ellipsize = TextUtils.TruncateAt.END
        }
        info.addView(advertiser, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(4) })
        val body = TextView(context).apply {
            setTextColor(Color.argb(217, 255, 255, 255)); setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f); typeface = Typeface.create(font, Typeface.NORMAL)
            maxLines = 2; ellipsize = TextUtils.TruncateAt.END
        }
        info.addView(body, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(2) })
        val cta = Button(context).apply {
            isAllCaps = false; setTextColor(Color.WHITE); setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f); typeface = Typeface.create(font, Typeface.BOLD)
            background = GradientDrawable().apply { setColor(accent); cornerRadius = dp(14).toFloat() }
            stateListAnimator = null; minHeight = dp(44); minimumHeight = dp(44)
        }
        info.addView(cta, LinearLayout.LayoutParams(MATCH_PARENT, dp(44)).apply { topMargin = dp(12) })
        root.addView(info, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, Gravity.BOTTOM).apply {
            marginStart = dp(18 + inset); marginEnd = dp(18); bottomMargin = dp(18)
        })

        // assets → views (hidden when the ad has none)
        headline.text = nativeAd.headline
        adView.headlineView = headline
        nativeAd.icon?.drawable?.let { icon.setImageDrawable(it) } ?: run { icon.visibility = View.GONE }
        adView.iconView = icon
        advertiser.text = nativeAd.advertiser ?: nativeAd.store ?: ""
        advertiser.visibility = if (advertiser.text.isNullOrEmpty()) View.GONE else View.VISIBLE
        adView.advertiserView = advertiser
        body.text = nativeAd.body ?: ""
        body.visibility = if (body.text.isNullOrEmpty()) View.GONE else View.VISIBLE
        adView.bodyView = body
        cta.text = nativeAd.callToAction ?: ""
        cta.visibility = if (cta.text.isNullOrEmpty()) View.GONE else View.VISIBLE
        adView.callToActionView = cta

        adView.setNativeAd(nativeAd)
        return adView
    }
}
