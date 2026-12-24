import SwiftUI
import UIKit

/// Fresh frames from the recorder's existing decoder until the video layer is ready.
struct StartupPreview: View {
    @EnvironmentObject private var store: NvrStore
    @Environment(\.scenePhase) private var phase
    let camera: NvrCamera
    let tick: Int
    @State private var frame: UIImage?
    @State private var fallback = false

    var body: some View {
        let url = store.endpoint("/eacnvr/preview.jpg", query: [
            URLQueryItem(name: "cam", value: camera.id)
        ])
        ZStack {
            if let frame, !fallback {
                Image(uiImage: frame).resizable().scaledToFit()
                    .accessibilityLabel("Anteprima in attesa del video")
            } else if fallback {
                CameraSnapshot(camera: camera, tick: tick)
            } else {
                ProgressView().tint(.white)
            }
        }
        .allowsHitTesting(false)
        .task(id: phase == .active ? url : nil) {
            frame = CameraThumbs.image(url, maxAge: 5)
            fallback = false
            guard phase == .active, let url else { return }
            if store.baseURL?.port == 8766 { fallback = true; return }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.4)
            request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
            while !Task.isCancelled {
                do {
                    let (data, response) = try await URLSession.shared.data(for: request)
                    guard !Task.isCancelled else { return }
                    let status = (response as? HTTPURLResponse)?.statusCode
                    if status == 200, data.count < 1_048_576, let image = await decodePreview(data) {
                        try Task.checkCancellation()
                        CameraThumbs.remember(image, url)
                        frame = image
                        fallback = false
                    } else {
                        fallback = true
                        if status != 503 { return }
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    fallback = true
                }
                do { try await Task.sleep(nanoseconds: fallback ? 1_500_000_000 : 310_000_000) }
                catch { return }
            }
        }
    }
}
