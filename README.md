> **Musik** is a modified copy of [Amperfy](https://github.com/BLeeEZ/amperfy) by Maximilian Bauer,
> changed by TheBeachLab from 24 December 2026 on and distributed under the same licence, GPL 3
> (see `LICENSE`). Branch `master` is Amperfy unchanged; Musik is the branch `musik`. Inside the code the
> project, its modules and files keep the name Amperfy, so that new releases of it can be brought in.
>
> What differs: its own name, identifier, logo and icons; no CarPlay yet; a song can be removed from a Navidrome server that runs the Musik trash service; songs added to a playlist without a connection are kept and sent later, for Subsonic and Navidrome accounts. Where the server takes form POST (OpenSubsonic `formPost`, as Navidrome does), a playlist change is protected from being sent twice by a dropped connection. Home also has the sections Recently Played Songs (played on this device) and Newest Songs; an account can have a picture, which stays on the device.

# <img src=".github/Icon-40.png" width="40" alt="" /> Musik

## Basics

Musik is an iOS/iPadOS/macOS app written in Swift to interact with a [Navidrome](https://www.navidrome.org), [Subsonic](http://www.subsonic.org) or [Ampache](http://ampache.github.io) server.

## Features

- Multi account
- Offline mode
- Gapless playback for appropriate media file formats
- Music and Radio support (the podcasts of Amperfy are left out)
- Siri play media command, Siri Shortcuts and App Intents
- Equalizer
- Replay gain
- Sleep timer
- 5 star song rating
- Favorite song
- Sleep Timer
- Scrobbling

## Requirements

* Xcode 26, Swift 6

## Getting Started

1. Check out the latest version of the project:
  ```
  git clone https://github.com/TheBeachLab/Musik.git
  cd Musik
  ```

3. Open the `Amperfy.xcodeproj` file.

4. Build and run the "Amperfy" scheme

  >Real device testing: Musik has Siri support. To test it on a real device a developer certificate with granted access to `com.apple.developer.siri` is required. To test Musik without Siri clear all entries in `Amperfy/Amperfy.entitlements`.

## Contribution

Pull requests are always welcome. Please execute `AmperfyKitTests` to ensure code quality. Running tests will trigger [SwiftFormat](https://github.com/nicklockwood/SwiftFormat) to apply the [Google Swift Style Guide](https://google.github.io/swift), as configured by [Google-SwiftFormat-Config](https://github.com/NoemiRozpara/Google-SwiftFormat-Config). You can also apply the code style manually by executing `./BuildTools/applyFormat.sh`.

## Attributions

- [AudioStreaming](https://github.com/dimitris-c/AudioStreaming) by [Dimitris C.](https://github.com/dimitris-c) is licensed under [MIT License](https://github.com/dimitris-c/AudioStreaming/blob/main/LICENSE)
- [MarqueeLabel](https://github.com/cbpowell/MarqueeLabel) by [Charles Powell](https://github.com/cbpowell) is licensed under [MIT License](https://github.com/cbpowell/MarqueeLabel/blob/master/LICENSE)
- [ID3TagEditor](https://github.com/chicio/ID3TagEditor) by [Fabrizio Duroni](https://github.com/chicio) is licensed under [MIT License](https://github.com/chicio/ID3TagEditor/blob/master/LICENSE.md)
- [CoreDataMigrationRevised-Example](https://github.com/wibosco/CoreDataMigrationRevised-Example) by [William Boles](https://github.com/wibosco) is licensed under [MIT License](https://github.com/wibosco/CoreDataMigrationRevised-Example/blob/master/LICENSE)
- [VYPlayIndicator](https://github.com/obrhoff/VYPlayIndicator) by [Dennis Oberhoff](https://github.com/obrhoff) is licensed under [MIT License](https://github.com/obrhoff/VYPlayIndicator/blob/master/LICENSE)
- [CallbackURLKit](https://github.com/phimage/CallbackURLKit) by [Eric Marchand](https://github.com/phimage) is licensed under [MIT License](https://github.com/phimage/CallbackURLKit/blob/master/LICENSE)
- [DominantColors](https://github.com/DenDmitriev/DominantColors) by [Den Dmitriev](https://github.com/DenDmitriev) is licensed under [MIT License](https://github.com/DenDmitriev/DominantColors/blob/main/LICENSE)
- [AudioVisualizerKit](https://github.com/Kyome22/AudioVisualizerKit) by [Takuto NAKAMURA (Kyome)](https://github.com/Kyome22) is licensed under [MIT License](https://github.com/Kyome22/AudioVisualizerKit/blob/main/LICENSE)
- [Alamofire](https://github.com/Alamofire/Alamofire) by [Alamofire](https://github.com/Alamofire) is licensed under [MIT License](https://github.com/Alamofire/Alamofire/blob/master/LICENSE)
- [Ifrit](https://github.com/ukushu/Ifrit) by [Andrii Vynnychenko](https://github.com/ukushu) is licensed under [MIT License](https://github.com/ukushu/Ifrit/blob/main/LICENSE.md)
- [swift-collections](https://github.com/apple/swift-collections) by [Apple](https://github.com/apple) is licensed under [Apache License 2.0](https://github.com/apple/swift-collections/blob/main/LICENSE.txt)
- [iOS-swiftUI-spotify-equalizer](https://github.com/urvi-k/iOS-swiftUI-spotify-equalizer) by [urvi koladiya](https://github.com/urvi-k) is licensed under [MIT License](https://github.com/urvi-k/iOS-swiftUI-spotify-equalizer/blob/main/LICENSE)

**License:** [GPLv3](LICENSE), the license of Amperfy, on which Musik is based

**Special thanks:** [Dirk Hildebrand](https://apps.apple.com/us/developer/dirk-hildebrand/id654444924)
