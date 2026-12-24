//
//  PlaylistTableCell.swift
//  Amperfy
//
//  Created by Maximilian Bauer on 09.03.19.
//  Copyright (c) 2019 Maximilian Bauer. All rights reserved.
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
import UIKit

class PlaylistTableCell: BasicTableCell {
  @IBOutlet
  weak var nameLabel: UILabel!
  @IBOutlet
  weak var entityImage: EntityImageView!
  @IBOutlet
  weak var infoLabel: UILabel!

  static var rowHeight: CGFloat { scaledRowHeight(contentHeight: 70.0) }

  private var playlist: Playlist?
  private var rootView: UITableViewController?

  func display(playlist: Playlist, rootView: UITableViewController?) {
    self.playlist = playlist
    self.rootView = rootView
    nameLabel.text = playlist.name
    entityImage.display(
      theme: appDelegate.storage.settings.accounts.getSetting(playlist.account?.info).read
        .themePreference,
      container: playlist
    )
    infoLabel.accessibilityLabel = nil
    infoLabel.adjustsFontSizeToFitWidth = false
    infoLabel.attributedText = nil
    infoLabel.textColor = .secondaryLabel
    infoLabel.text = playlist.info(
      for: playlist.account?.apiType.asServerApiType,
      details: DetailInfoType(type: .short, settings: appDelegate.storage.settings)
    )
    infoLabel.textAlignment = (traitCollection.horizontalSizeClass == .regular) ? .right : .left
    accessoryType = .disclosureIndicator
    backgroundColor = .systemBackground
  }

  /// Shows that the playlist already holds songs that are about to be added.
  /// To be called after `display`.
  func displayMark(songCount: Int, ofSongsToAdd songsToAddCount: Int) {
    guard songCount > 0 else { return }
    let color = appDelegate.storage.settings.accounts.getSetting(playlist?.account?.info).read
      .themePreference.asColor
    let text = songCount >= songsToAddCount ?
      "Already added" : "\(songCount) of \(songsToAddCount) already added"
    // the wide layout has room for the mark or the number of songs, not for both
    let isWide = traitCollection.horizontalSizeClass == .regular
    let details = isWide ? nil : infoLabel.text
    infoLabel.adjustsFontSizeToFitWidth = isWide
    infoLabel.minimumScaleFactor = isWide ? 0.7 : 0
    let font: UIFont = infoLabel.font

    let mark = NSMutableAttributedString()
    if let image = UIImage(
      systemName: songCount >= songsToAddCount ? "checkmark.circle.fill" : "checkmark.circle",
      withConfiguration: UIImage.SymbolConfiguration(font: font)
    ) {
      mark.append(NSAttributedString(attachment: NSTextAttachment(
        image: image.withTintColor(color, renderingMode: .alwaysOriginal)
      )))
      mark.append(NSAttributedString(string: " "))
    }
    mark.append(NSAttributedString(
      string: text,
      attributes: [.foregroundColor: UIColor.label]
    ))
    if let details, !details.isEmpty {
      mark.append(NSAttributedString(
        string: " \u{2022} \(details)",
        attributes: [.foregroundColor: UIColor.secondaryLabel]
      ))
    }
    mark.addAttribute(.font, value: font, range: NSRange(location: 0, length: mark.length))
    let textAlignment = infoLabel.textAlignment
    infoLabel.attributedText = mark
    infoLabel.textAlignment = textAlignment
    infoLabel.accessibilityLabel = [text, details].compactMap { $0 }.joined(separator: ", ")
  }
}
