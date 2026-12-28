package com.example.volunteersApp.general

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Email
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EmailVerificationScreen(
    viewModel: EmailVerificationViewModel,
    onVerificationSuccess: () -> Unit,
    onBackToLogin: () -> Unit
) {
    val uiState by viewModel.uiState.collectAsState()
    var verificationCode by rememberSaveable { mutableStateOf("") }
    var phoneOtpCode by rememberSaveable { mutableStateOf("") }
    val hasVerificationSession = uiState.email.isNotBlank()

    LaunchedEffect(uiState.verificationSuccess) {
        if (uiState.verificationSuccess) {
            onVerificationSuccess()
        }
    }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Verify account", fontWeight = FontWeight.SemiBold) },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.surface
                )
            )
        },
        containerColor = androidx.compose.ui.graphics.Color.Transparent
    ) { padding ->
        AuthScreenBackground(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .imePadding()
                    .padding(AuthScreenPadding),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                AuthHeroPanel(
                    title = "Verify account",
                    subtitle = "Use the email code or a phone OTP to finish setup."
                )

                if (hasVerificationSession) {
                    Text(
                        text = uiState.email,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        textAlign = TextAlign.Center
                    )
                } else {
                    AuthFormCard {
                        Text(
                            text = "Sign in first so verification stays tied to your account.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        AuthPrimaryButton(text = "Back to sign in", onClick = onBackToLogin)
                    }
                }

                if (hasVerificationSession) {
                    AuthFormCard {
                        Text(
                            text = "Email code",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold
                        )
                        Text(
                            text = "Enter the latest 6-digit code from your email.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        AuthTextField(
                            value = verificationCode,
                            onValueChange = { verificationCode = it.filter { char -> char.isDigit() }.take(6) },
                            label = "Verification code",
                            placeholder = "123456",
                            icon = Icons.Default.Email,
                            keyboardType = KeyboardType.Number,
                            enabled = !uiState.isLoading
                        )
                        AuthPrimaryButton(
                            text = "Verify code",
                            loading = uiState.isLoading,
                            loadingText = "Verifying...",
                            enabled = verificationCode.length == 6,
                            onClick = { viewModel.verifyCode(verificationCode) }
                        )
                    }

                    AuthFormCard {
                        Text(
                            text = "Phone OTP",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold
                        )
                        Text(
                            text = uiState.maskedPhone?.let { "Phone: $it" } ?: "Phone: not available",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        AuthSecondaryButton(
                            text = if (uiState.phoneOtpCooldownSeconds > 0) {
                                "Send phone OTP (${uiState.phoneOtpCooldownSeconds}s)"
                            } else {
                                "Send phone OTP"
                            },
                            onClick = { viewModel.requestPhoneOtp() },
                            enabled = !uiState.isRequestingPhoneOtp &&
                                !uiState.isVerifyingPhoneOtp &&
                                uiState.phoneOtpCooldownSeconds == 0,
                            loading = uiState.isRequestingPhoneOtp
                        )
                        AuthTextField(
                            value = phoneOtpCode,
                            onValueChange = { input ->
                                phoneOtpCode = input.filter { it.isDigit() }.take(6)
                            },
                            label = "Phone OTP",
                            placeholder = "123456",
                            keyboardType = KeyboardType.Number,
                            enabled = !uiState.isVerifyingPhoneOtp
                        )
                        AuthPrimaryButton(
                            text = "Verify phone OTP",
                            loading = uiState.isVerifyingPhoneOtp,
                            loadingText = "Verifying...",
                            enabled = phoneOtpCode.length == 6,
                            onClick = { viewModel.verifyPhoneOtp(phoneOtpCode) }
                        )
                    }

                    AuthSecondaryButton(
                        text = if (uiState.resendCooldownSeconds > 0) {
                            "Resend email (${uiState.resendCooldownSeconds}s)"
                        } else {
                            "Resend verification email"
                        },
                        onClick = { viewModel.resendVerificationEmail() },
                        enabled = !uiState.isResending && !uiState.isLoading && uiState.resendCooldownSeconds == 0,
                        loading = uiState.isResending
                    )
                }

                uiState.error?.let { AuthMessageBanner(text = it, isError = true) }
                uiState.info?.let { AuthMessageBanner(text = it, isError = false) }

                TextButton(
                    onClick = {
                        viewModel.signOutToLogin()
                        onBackToLogin()
                    }
                ) {
                    Text("Back to sign in")
                }

                AuthScreenFooter()
            }
        }
    }
}
