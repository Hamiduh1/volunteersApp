import SwiftUI

struct AdminHomeView: View {
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("Admin Console")
                    .font(.title2).bold()
                Text("Admin and owner screens are now wired for iOS migration. More workflows can be added in this folder.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding()
            .navigationTitle("Admin")
        }
    }
}
