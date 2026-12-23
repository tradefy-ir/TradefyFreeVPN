# TradefyVPN

<p align="center">
  <img src="images/AppLogo.png" alt="TradefyVPN" width="128" />
</p>

<p align="center">
  <strong>فیلترشکن رایگان اندروید و ویندوز با هسته Xray</strong><br />
  Free Android and Windows VPN powered by Xray
</p>

<p align="center">
  <a href="https://github.com/tradefy-ir/TradefyFreeVPN/releases/latest"><img alt="GitHub release" src="https://img.shields.io/github/v/release/tradefy-ir/TradefyFreeVPN?style=flat-square" /></a>
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" /></a>
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%20%7C%20Windows-green?style=flat-square" />
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-Android%20%7C%20Windows-04599C?style=flat-square" />
  <img alt="Xray" src="https://img.shields.io/badge/Xray-26.9.9-blue?style=flat-square" />
</p>

<p align="center">
  <img src="images/startApp.png" alt="TradefyVPN splash" width="280" />
</p>

TradefyVPN یک کلاینت VPN متن‌باز برای **اندروید** و **ویندوز** است. لینک‌های اشتراک Xray را دریافت می‌کند، پینگ واقعی هر سرور را می‌سنجد و اتصال را از طریق هستهٔ **Xray 26.9.9** برقرار می‌کند.

TradefyVPN is an open-source VPN client for **Android** and **Windows**. It fetches Xray subscription links, measures real server delay, and connects through the **Xray 26.9.9** core.

وب‌سایت: [tradefy.ir](https://www.tradefy.ir/fa)

---

## دانلود

آخرین نسخه (**1.0.15**) را از صفحهٔ [Releases](https://github.com/tradefy-ir/TradefyFreeVPN/releases/latest) بگیرید.

### اندروید

| فایل | مناسب برای |
| --- | --- |
| `TradefyVPN-1.0.15-arm64-v8a.apk` | بیشتر گوشی‌های امروزی (پیشنهادی) |
| `TradefyVPN-1.0.15-armeabi-v7a.apk` | گوشی‌های ۳۲ بیتی قدیمی |
| `TradefyVPN-1.0.15-x86_64.apk` | برخی تبلت‌ها و امولاتور |
| `TradefyVPN-1.0.15-universal.apk` | هر سه معماری در یک فایل |

- حداقل اندروید: **۷.۰ (API 24)**
- اگر نسخهٔ قبلی با امضای دیگری نصب شده باشد، اول آن را حذف کنید.

### ویندوز

| فایل | مناسب برای |
| --- | --- |
| `TradefyVPN-1.0.15-windows-x64.zip` | ویندوز ۱۰ و ۱۱ (۶۴ بیتی) |

فایل zip را از حالت فشرده خارج کنید و `tradefy_vpn.exe` را اجرا کنید. نیازی به نصب نیست. هستهٔ `xray.exe` و فایل‌های `geoip.dat` و `geosite.dat` همراه بسته هستند و باید کنار `tradefy_vpn.exe` بمانند.

---

## ویژگی‌ها

- هستهٔ **Xray 26.9.9**
  - اندروید: از طریق [`flutter_v2ray_client`](https://pub.dev/packages/flutter_v2ray_client) `3.5.0`
  - ویندوز: `xray.exe` همراه برنامه
- دریافت خودکار کانفیگ از لینک‌های اشتراک (VLESS، Trojan و پروتکل‌های سازگار)
- تست پینگ واقعی و هم‌زمان همهٔ سرورها
- نمایش سرعت آپلود و دانلود در حین اتصال (زنده)
- نام‌گذاری خودکار سرورها و امکان ساخت یک لیست جداگانه با عنوان **Special Servers**
- رابط فارسی راست‌به‌چپ
- تبلیغ ۵ ثانیه‌ای قبل از اتصال
- قطع خودکار بعد از حداکثر **۶ ساعت** نشست
- تازه‌سازی لیست اشتراک هنگام باز شدن برنامه و هر یک ساعت (بدون قطع اتصال فعال)
- قطع اتصال از نوتیفیکیشن VPN در اندروید

### تفاوت‌های اندروید و ویندوز

- **اندروید:** اتصال از طریق `VpnService` سیستم‌عامل برقرار می‌شود و کل ترافیک دستگاه از تونل عبور می‌کند.
- **ویندوز:** برنامه فقط روی **پروکسی سیستم** کار می‌کند (`127.0.0.1:10809`). هنگام اتصال، مقدارهای قبلی پروکسی ذخیره می‌شوند و هنگام قطع اتصال به حالت قبل برمی‌گردند. برنامه‌هایی که از پروکسی سیستم استفاده نمی‌کنند از تونل عبور نمی‌کنند.
- **ویندوز:** دامنهٔ هر سرور قبل از اتصال به IPv4 تبدیل می‌شود و نام اصلی برای TLS/WebSocket حفظ می‌شود. این کار از کند شدن اتصال روی مسیرهای معیوب IPv6 جلوگیری می‌کند.
- **ویندوز:** تست پینگ روی یک اتصال TLS گرم انجام می‌شود و سریع‌ترین نتیجه گزارش می‌شود.

---

## ساخت از سورس

نیازمندی‌ها:

- [Flutter](https://docs.flutter.dev/get-started/install) (نسخهٔ Dart مطابق `pubspec.yaml`: `^3.13.0`)
- اندروید: Android SDK (API 24 به بالا) و JDK ۱۷
- ویندوز: Visual Studio 2022 با workload «Desktop development with C++»

```bash
git clone https://github.com/tradefy-ir/TradefyFreeVPN.git
cd TradefyFreeVPN
flutter pub get
```

اجرا روی دستگاه یا ویندوز:

```bash
flutter run
```

### خروجی اندروید

```bash
# Universal
flutter build apk --release

# جداگانه برای هر معماری
flutter build apk --release --split-per-abi
```

فایل‌ها در مسیر `build/app/outputs/flutter-apk/` ساخته می‌شوند.

### خروجی ویندوز

```bash
flutter build windows --release
```

فایل‌ها در مسیر `build/windows/x64/runner/Release/` ساخته می‌شوند. برای ساخت بستهٔ انتشار، همهٔ فایل‌های این پوشه به‌جز فایل‌های `.old` را در یک zip قرار دهید.

### امضای نسخهٔ انتشار اندروید

برای انتشار عمومی، یک keystore اختصاصی بسازید و مسیر آن را در `android/key.properties` قرار دهید. اگر این فایل نباشد، نسخهٔ release با امضای debug ساخته می‌شود. این فایل و خود keystore را هرگز در گیت قرار ندهید.

---

## پیکربندی

تنظیمات اصلی در [`lib/core/config/app_config.dart`](lib/core/config/app_config.dart) است:

- لینک‌های اشتراک Xray (`subscriptionUrls`)
- لینک لیست اختیاری Special Servers (`specialSubscriptionUrl`)
- مدت تبلیغ قبل از اتصال (۵ ثانیه)
- سقف نشست (۶ ساعت)
- فاصلهٔ تازه‌سازی اشتراک (یک ساعت)
- نشانی تست پینگ (`delayTestUrl`)
- آدرس سایت Tradefy

---

## ساختار پروژه

```text
lib/
  core/          تنظیمات، تم و ابزارهای Xray
  data/          اشتراک، کش و مدل‌ها
  features/      صفحات اسپلش، خانه و تبلیغ اتصال
  services/      هسته Xray (اندروید و ویندوز)، پینگ و نشست
  state/         کنترلر VPN
android/         VpnService، نوتیفیکیشن و امضای انتشار
windows/         برنامه ویندوز و هستهٔ xray.exe همراه آن
images/          لوگو، اسپلش و بنر
```

---

## English

TradefyVPN is a free, open-source VPN client for Android and Windows, built with Flutter and Xray 26.9.9.

- **Android (7.0+, API 24):** uses `flutter_v2ray_client` 3.5.0 and connects through Android `VpnService`.
- **Windows 10/11 (64-bit):** ships `xray.exe` with the app and routes traffic through the Windows system proxy (`127.0.0.1:10809`). The old proxy settings are restored on disconnect. Apps that ignore the system proxy do not use the tunnel.
- Fetches subscription configs, shows live ping, and shows live upload and download speed.
- Persian RTL UI, 5-second ad before connecting, auto-disconnect after 6 hours.
- Optional **Special Servers** list from a separate subscription URL.

Latest release: [v1.0.15](https://github.com/tradefy-ir/TradefyFreeVPN/releases/latest). On Android, prefer the `arm64-v8a` APK. On Windows, extract the zip and run `tradefy_vpn.exe`.

Build from source:

```bash
flutter pub get
flutter build apk --release --split-per-abi   # Android
flutter build windows --release               # Windows
```

---

## مجوز

این پروژه تحت مجوز [MIT](LICENSE) منتشر می‌شود.

---

## سلب مسئولیت

این برنامه برای دسترسی آزاد به اینترنت ساخته شده است. استفاده از آن باید مطابق قوانین محل زندگی شما باشد. نویسندگان مسئولیتی در قبال نحوهٔ استفاده از نرم‌افزار ندارند.
