//
//  SwitchableNetworkMonitor.swift
//  AmperfyKitTests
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

@testable import AmperfyKit
import Foundation

/// A network the test switches on and off.
final class MOCK_SwitchableNetworkMonitor: NetworkMonitorFacade {
  private let isConnected: Atomic<Bool>

  init(isConnectedToNetwork: Bool = true) {
    self.isConnected = Atomic<Bool>(wrappedValue: isConnectedToNetwork)
  }

  var connectionTypeChangedCB: ConnectionTypeChangedCallack? { get { nil } set {} }
  var isConnectedToNetwork: Bool {
    get { isConnected.wrappedValue }
    set { isConnected.wrappedValue = newValue }
  }

  var isCellular: Bool { false }
  var isWifiOrEthernet: Bool { isConnectedToNetwork }
}
