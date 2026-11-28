import SwiftUI

struct SessionGalleryView: View {
    let store: SessionGalleryStore
    let theme: NocturneTheme

    @Environment(\.dismiss) private var dismiss
    @State private var filterStackedOnly = false
    @State private var selectedRecord: CaptureSessionRecord?

    private var filteredRecords: [CaptureSessionRecord] {
        filterStackedOnly ? store.records.filter(\.isStacked) : store.records
    }

    var body: some View {
        NavigationStack {
            Group {
                if filteredRecords.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)
                            ],
                            spacing: 10
                        ) {
                            ForEach(filteredRecords) { record in
                                Button {
                                    selectedRecord = record
                                } label: {
                                    sessionTile(record)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Capture Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        filterStackedOnly.toggle()
                    } label: {
                        Text(filterStackedOnly ? "Stacked" : "All")
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(theme.accent)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(theme.accent)
                }
            }
            .sheet(item: $selectedRecord) { record in
                sessionDetailSheet(record)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.stack")
                .font(.system(size: 44))
                .foregroundStyle(theme.accent)
            Text("No Capture Sessions Yet")
                .font(.headline)
                .foregroundStyle(theme.primaryText)
            Text("Every single frame and Metal-stacked astro capture you take is logged here with its exposure, lens, and stacking metadata alongside the full-resolution image in Photos.")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sessionTile(_ record: CaptureSessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if let img = store.thumbnailImage(for: record) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 140)
                        .clipped()
                        .colorMultiply(theme.isRedNightMode ? Color(red: 1.0, green: 0.25, blue: 0.25) : .white)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 140)
                        .overlay(
                            Image(systemName: "sparkles")
                                .foregroundStyle(theme.secondaryText)
                        )
                }

                Text(record.isStacked ? "\(record.framesAccepted)F STACK" : record.formatLabel)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(theme.accent, in: Capsule())
                    .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text(record.presetName)
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.primaryText)
                .lineLimit(1)

            Text("ISO \(ExposureFormatter.formatISO(record.iso)) · \(ExposureFormatter.formatShutter(record.shutterSeconds))")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
        }
        .padding(8)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.hudBorder, lineWidth: 1)
        )
    }

    private func sessionDetailSheet(_ record: CaptureSessionRecord) -> some View {
        NavigationStack {
            List {
                if let img = store.thumbnailImage(for: record) {
                    Section {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Session Details") {
                    detailRow("Preset", record.presetName)
                    detailRow("Pipeline Mode", record.modeLabel)
                    detailRow("Captured", record.date.formatted(date: .abbreviated, time: .shortened))
                    detailRow("Lens", record.lensName)
                    detailRow("ISO", ExposureFormatter.formatISO(record.iso))
                    detailRow("Shutter", ExposureFormatter.formatShutter(record.shutterSeconds))
                    detailRow("Format", record.formatLabel)
                }

                if record.isStacked {
                    Section("Stacking Summary") {
                        detailRow("Frames Captured", "\(record.framesCaptured)")
                        detailRow("Frames Stacked", "\(record.framesAccepted)")
                        if record.framesRejectedLucky > 0 {
                            detailRow("Dropped (Lucky Imaging)", "\(record.framesRejectedLucky)")
                        }
                        detailRow("16-bit TIFF Exported", record.exported16BitTIFF ? "Yes" : "No")
                        detailRow("Timelapse MP4 Exported", record.exportedTimelapse ? "Yes" : "No")
                    }
                }

                Section {
                    Button("Remove from Session Log", role: .destructive) {
                        store.delete(id: record.id)
                        selectedRecord = nil
                    }
                }
            }
            .navigationTitle(record.presetName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { selectedRecord = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.monospaced())
        }
    }
}
