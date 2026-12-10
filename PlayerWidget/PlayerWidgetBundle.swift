//
//  PlayerWidgetBundle.swift
//  PlayerWidget
//
//  Created by CLQ on 07/12/2025.
//

import WidgetKit
import SwiftUI

@main
struct PlayerWidgetBundle: WidgetBundle {
    var body: some Widget {
        PlayerWidget()
        PlayerCoverWidget()
        PlaylistWidget()
        #if YE_WIDGET_TEST
        YeTest1()
        YeTest2()
        YeTest3()
        YeTest4()
        #endif
        // PlayerWidgetControl() - Control Center widget (iOS 18+)
        // PlayerWidgetLiveActivity() - Live Activity / Dynamic Island
    }
}
