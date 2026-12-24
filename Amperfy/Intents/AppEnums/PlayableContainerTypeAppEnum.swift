//
//  PlayableContainerTypeAppEnum.swift
//  Amperfy
//
//  Created by Maximilian Bauer on 24.12.25.
//  Copyright (c) 2025 Maximilian Bauer. All rights reserved.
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

import AppIntents
import Foundation

enum PlayableContainerTypeAppEnum: Int, AppEnum {
  // The numbers are those of Amperfy, where 2 and 6 are podcast episodes and podcasts
  case artist = 0
  case song = 1
  case playlist = 3
  case album = 4
  case genre = 5
  case radio = 7

  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Playable Container Type")
  static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .artist: "Artist",
    .song: "Song",
    .playlist: "Playlist",
    .album: "Album",
    .genre: "Genre",
    .radio: "Radio",
  ]
}
