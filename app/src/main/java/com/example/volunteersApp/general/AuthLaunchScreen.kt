package com.example.volunteersApp.general

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
fun AuthLaunchScreen(
    onSignIn: () -> Unit,
    onCreateAccount: () -> Unit,
    onVerifyEmail: () -> Unit,
    onForgotPassword: () -> Unit
) {
    AuthScreenBackground(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(AuthScreenPadding),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            AuthHeroPanel(
                title = "Welcome",
                subtitle = "Sign in to open the dashboard for your account role."
            )

            AuthDashboardStrip(
                title = "Roles",
                items = listOf("Volunteer", "Organizer", "Employer", "Admin")
            )

            AuthFormCard {
                Text(
                    text = "Get started",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold
                )
                Text(
                    text = "Use the role you chose when you created the account.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                AuthPrimaryButton(text = "Sign in", onClick = onSignIn)
                AuthSecondaryButton(text = "Create account", onClick = onCreateAccount)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    AuthSecondaryButton(
                        text = "Verify email",
                        onClick = onVerifyEmail,
                        modifier = Modifier.weight(1f)
                    )
                    AuthSecondaryButton(
                        text = "Forgot password",
                        onClick = onForgotPassword,
                        modifier = Modifier.weight(1f)
                    )
                }
            }

            AuthScreenFooter()
        }
    }
}
