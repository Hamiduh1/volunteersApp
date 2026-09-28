import SwiftUI

struct AdvancedToolsHomeView: View {
    let user: AppSessionUser

    var body: some View {
        NavigationStack {
            List {
                Section("Communication") {
                    NavigationLink("Social Inbox") {
                        ConversationsListView(user: user)
                    }
                    NavigationLink("Dating & Blind Date") {
                        DateHubView(user: user)
                    }
                }

                Section("Live") {
                    NavigationLink("Live Sessions") {
                        LiveSessionsView(user: user)
                    }
                }

                Section("Payments") {
                    NavigationLink("Payment Methods & Payout") {
                        PaymentMethodsView(user: user)
                    }
                }

                Section("Help & Policies") {
                    NavigationLink("AI Assistant") {
                        AIAssistantView(context: .tools)
                    }
                    NavigationLink("Privacy Policy") {
                        PrivacyPolicyView()
                    }
                    NavigationLink("Terms & Conditions") {
                        TermsAndConditionsView()
                    }
                    NavigationLink("Support Center") {
                        SupportCenterView()
                    }
                }
            }
            .navigationTitle("Tools")
        }
    }
}
