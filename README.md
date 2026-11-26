# Filament Hub (Flutter, Android + iOS)

## Сборка
1. Поставь Flutter: https://docs.flutter.dev/get-started/install
2. В папке проекта:
   flutter create . --platforms=android,ios
   flutter pub get
   flutter run                  # на подключённом телефоне
   flutter build apk --release  # build/app/outputs/flutter-apk/app-release.apk
   (iOS: flutter build ios — нужен Mac + Xcode)

## ОБЯЗАТЕЛЬНО после `flutter create`
Android — android/app/src/main/AndroidManifest.xml:
  перед <application>:  <uses-permission android:name="android.permission.INTERNET"/>
  в тег <application>:  android:usesCleartextTraffic="true"
  (иначе http на локальный IP заблокирован)
  android/app/build.gradle: minSdkVersion 21 и выше

iOS — ios/Runner/Info.plist внутрь <dict>:
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
  <key>NSLocalNetworkUsageDescription</key><string>Доступ к принтеру в локальной сети</string>

## Реальная отправка файлов (выключи «Демо-режим» в разделе «Я»)
Поддерживается принтер с Klipper + Moonraker (порт 7125).
- .gcode — уходит на принтер как есть.
- .3mf, нарезанный в Orca/Bambu Studio — G-code достаётся из архива и уходит на принтер.
  Важно: G-code должен быть нарезан под твой принтер.
- .stl и ненарезанный .3mf — нужен server/slicer_server.py (PrusaSlicer CLI).
  Адрес сервера укажи в «Я» → «Подключение и принтеры».

## Пока не сделано
- Bambu Lab (LAN: FTPS + MQTT), OctoPrint — профили сохраняются, отправка не работает.
- Видео с камеры (только заглушка и сохранение URL).
- Скачивание моделей из каталога (каталог демонстрационный).
- Реальный RFID-ридер (скан в приложении симулируется).
