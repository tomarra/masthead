import SwiftUI

/// Site › Manage Site's screens. The content column lists them and the detail column shows the one
/// picked, the same way posts and drafts work, so the window keeps one navigation stack and the toolbar
/// always has the content column's title.
enum ManageSitePage: String, CaseIterable, Identifiable {
    case tags = "Tags"
    case pages = "Pages"
    case settings = "Settings"
    case assets = "Images and Assets"

    var id: Self { self }

    var systemImage: String {
        switch self {
        case .tags: "tag"
        case .pages: "doc.richtext"
        case .settings: "slider.horizontal.3"
        case .assets: "photo.on.rectangle"
        }
    }
}

struct ManageSiteList: View {
    @Binding var selection: ManageSitePage?

    var body: some View {
        List(ManageSitePage.allCases, selection: $selection) { page in
            Label(page.rawValue, systemImage: page.systemImage).tag(page)
        }
        .navigationTitle("Manage Site")
    }
}

extension View {
    /// The maintenance PR's checks and merge in a sheet, from a Manage Site screen's toolbar.
    func maintenancePullRequestSheet(isPresented: Binding<Bool>, maintenance: SiteMaintenance) -> some View {
        sheet(isPresented: isPresented) {
            NavigationStack {
                ChorePullRequestView(maintenance: maintenance, addWord: { await maintenance.dictionary.add($0) })
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isPresented.wrappedValue = false }
                        }
                    }
            }
            #if os(macOS)
            .frame(minWidth: 520, minHeight: 560)
            #endif
        }
    }
}
