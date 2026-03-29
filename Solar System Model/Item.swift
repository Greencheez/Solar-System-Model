//
//  Item.swift
//  Solar System Model
//
//  Created by Asher Ciobo on 29/03/2026.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
