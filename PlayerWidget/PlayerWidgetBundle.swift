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
        YePlayPauseControl()
        YeShuffleAllControl()
        YeLastPlaylistControl()
        #if YE_WIDGET_TEST
        YeTest1()
        YeTest2()
        YeTest3()
        YeTest4()
        #endif
        // PlayerWidgetLiveActivity() - Live Activity / Dynamic Island
    }
}
