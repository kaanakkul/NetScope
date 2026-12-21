# NetScope

iOS 15+ ve SwiftUI için uygulama içi (on-device) HTTP/HTTPS ağ trafiği inceleme ve simülasyon Swift Package'ı.

## Özellikler

- **Hibrit Trafik Yakalama**: `URLSessionConfiguration` swizzling + `URLProtocol.registerClass` ile otomatik yakalama veya manuel `NetScope.shared.inject(into:)`
- **`httpBodyStream` ve TLS Desteği**: POST/PUT gövde koruma ve `URLAuthenticationChallenge` köprüsü (Alamofire `ServerTrustManager` uyumlu)
- **Rules & Network Conditions (`RuleStore`)**:
  - **Mocking**: Gerçek bir yanıttan tek dokunuşla mock kuralı oluşturma (`Mock` hızlı aksiyonu veya swipe action)
  - **Blocking**: Endpoint bazlı engelleme ve özel hata kodu/mesajı
  - **Request / Response Rewrite**: Header, method, status code ve body değiştirme
  - **Delay & Timeout**: Gecikme ve zaman aşımı simülasyonu
  - **Throttling Profilleri**: `Normal`, `4G / LTE`, `Slow Wi-Fi`, `3G`, `Edge / 2G`, `Offline`, `Always Timeout`
  - **Kalıcılık**: Kurallar ve aktif profil `UserDefaults` ile otomatik saklanır
- **Canlı Animasyonlu Floating Network İkonu**:
  - İstek atıldığında pulse ring + ikon yaylanması
  - Aktif istek varken dönen spinner yayı
  - Başarıda yeşil kenarlık parlaması, hata/engellemede kırmızı pulse + hafif titreşim, mock'ta mor pulse
  - İstek/hata sayaç rozeti (`99+` destekli) ve aktif kural noktası
- **Gelişmiş Inspector Arayüzü**:
  - `Requests` / `Endpoints` / `Rules` sekmeleri ve canlı durum şeridi
  - Status pill + kompakt Method menüsü + arama
  - Satır kaydırma (leading: `cURL`, trailing: `Block` / `Mock`)
  - Detay ekranında özet kartı, `Mock` / `Block` / `Delay` / `Rewrite` / `Replay` hızlı aksiyonları, görsel zamanlama çubukları, Pretty/Raw JSON ve gövde içi arama
  - POSIX uyumlu `cURL` oluşturucu ve iOS 16+ `ShareLink`

## Kurulum (Swift Package Manager)

`Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/kaanakkul/NetScope.git", from: "0.1.0")
]
```

## Hızlı Başlangıç

```swift
import NetScope

#if DEBUG
NetScope.shared.start(
    configuration: NetScopeConfiguration(
        maxStoredTransactions: 500,
        ignoredHosts: ["telemetry.example.com"],
        enableAutomaticInterception: true,
        enableShakeGesture: true,
        enableFloatingButton: true
    )
)
#endif
```

`UIScene` tabanlı uygulamalarda `configureWindow(_:)` veya `SceneDelegate` içinde sahne hazır olduğunda:

```swift
#if DEBUG
if let windowScene = window.windowScene {
    NetScope.shared.showFloatingButton(in: windowScene)
}
#endif
```

## Manuel `URLProtocol` Enjeksiyonu

```swift
NetScope.shared.start(
    configuration: NetScopeConfiguration(enableAutomaticInterception: false)
)

let configuration = URLSessionConfiguration.default
NetScope.shared.inject(into: configuration)
let session = URLSession(configuration: configuration)
```

## Inspector Arayüzünü Açma

```swift
NetScope.shared.presentInspector()
```

```swift
ContentView()
    .netScopeInspector(isPresented: $showInspector)
```

## Testleri Çalıştırma

```bash
swift test
```
