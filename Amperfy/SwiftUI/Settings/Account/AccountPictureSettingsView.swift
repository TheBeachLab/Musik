//
//  AccountPictureSettingsView.swift
//  Amperfy
//
//  Created by TheBeachLab on 24.12.26.
//  Copyright (c) 2026 TheBeachLab. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

import AmperfyKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - AccountPictureSettingsView

/// Shows the picture of the account and lets the user choose another one or remove it.
struct AccountPictureSettingsView: View {
  private static let diameter: CGFloat = 72

  let accountInfo: AccountInfo

  @State
  private var picker = AccountPicturePicker()
  @State
  private var picture: UIImage?
  @State
  private var errorMessage: String?

  private func reload() {
    picture = AccountPictureStore.shared.roundImage(for: accountInfo, diameter: Self.diameter)
  }

  private func save(_ picked: Result<Data, Error>) {
    do {
      try AccountPictureStore.shared.save(imageData: picked.get(), for: accountInfo)
      errorMessage = nil
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  var body: some View {
    SettingsSection {
      SettingsRow(title: "Account Picture") {
        Group {
          if let picture {
            Image(uiImage: picture)
          } else {
            Image(uiImage: .userCircle())
              .resizable()
              .renderingMode(.template)
              .foregroundStyle(.secondary)
          }
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .accessibilityHidden(true)
      }
      SettingsButtonRow(title: "Choose Photo") {
        picker.pickPhoto(onPicked: save)
      }
      SettingsButtonRow(title: "Choose File") {
        picker.pickFile(onPicked: save)
      }
      if picture != nil {
        SettingsButtonRow(title: "Remove Picture", actionType: .destructive) {
          AccountPictureStore.shared.delete(for: accountInfo)
          errorMessage = nil
        }
      }
      if let errorMessage {
        Text(errorMessage)
          .foregroundColor(.red)
          .font(.footnote)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .accountPictureChanged)) { _ in reload() }
    .onChange(of: accountInfo, initial: true) { reload() }
  }
}

// MARK: - AccountPicturePicker

/// Presented with UIKit from the top-most view controller, for the reason given at
/// `CertificateImporter`. The photo picker runs outside the app: it needs no permission.
@MainActor
final class AccountPicturePicker: NSObject {
  typealias PickedCallback = (Result<Data, Error>) -> ()

  private var onPicked: PickedCallback?

  /// `onPicked` is not called if the user cancels.
  func pickPhoto(onPicked: @escaping PickedCallback) {
    self.onPicked = onPicked
    var configuration = PHPickerConfiguration()
    configuration.filter = .images
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = self
    present(picker)
  }

  /// `onPicked` is not called if the user cancels.
  func pickFile(onPicked: @escaping PickedCallback) {
    self.onPicked = onPicked
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image])
    picker.delegate = self
    present(picker)
  }

  private func present(_ picker: UIViewController) {
    // on the Mac the settings have a window of their own
    let settingsWindow = UIApplication.shared.connectedScenes
      .compactMap { ($0.delegate as? SettingsSceneDelegate)?.window }.first
    var presenter = (settingsWindow ?? AppDelegate.mainSceneDelegate?.window)?.rootViewController
    while let presented = presenter?.presentedViewController {
      presenter = presented
    }
    presenter?.present(picker, animated: true)
  }

  private func finish(_ picked: Result<Data, Error>?) {
    // released: it holds the view, which holds this object
    let onPicked = onPicked
    self.onPicked = nil
    if let picked { onPicked?(picked) }
  }
}

// MARK: PHPickerViewControllerDelegate

extension AccountPicturePicker: PHPickerViewControllerDelegate {
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.delegate = nil
    picker.dismiss(animated: true)
    guard let photo = results.first else { return finish(nil) }
    _ = photo.itemProvider.loadDataRepresentation(for: .image) { data, error in
      Task { @MainActor in
        self.finish(data.map { .success($0) } ?? .failure(error ?? AccountPictureError.noPicture))
      }
    }
  }
}

// MARK: UIDocumentPickerDelegate

extension AccountPicturePicker: UIDocumentPickerDelegate {
  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    // The picker can report the same pick twice (e.g. on a double tap)
    controller.delegate = nil
    guard let url = urls.first else { return finish(nil) }
    let isScoped = url.startAccessingSecurityScopedResource()
    defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
    finish(Result { try Data(contentsOf: url) })
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }
}
