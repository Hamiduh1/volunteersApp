@file:OptIn(ExperimentalMaterial3Api::class)

package com.example.volunteersApp.general

import androidx.compose.foundation.clickable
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
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

@Composable
fun LoginScreen(
    viewModel: LoginViewModel,
    onLoginSuccess: () -> Unit,
    onForgotPassword: () -> Unit,
    onSignUp: () -> Unit
) {
    val uiState by viewModel.uiState.collectAsState()
    var email by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var passwordVisible by remember { mutableStateOf(false) }
    var rememberMe by rememberSaveable { mutableStateOf(false) }
    var phoneOtpCode by rememberSaveable { mutableStateOf("") }

    LaunchedEffect(uiState.loginSuccess) {
        if (uiState.loginSuccess) {
            onLoginSuccess()
        }
    }

    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = Color.Transparent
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
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                AuthHeroPanel(
                    title = "Welcome back",
                    subtitle = "Sign in and we will open the right dashboard for your role."
                )

                AuthFormCard {
                    AuthTextField(
                        value = email,
                        onValueChange = { email = it },
                        label = "Email",
                        placeholder = "your@email.com",
                        icon = Icons.Default.Email,
                        keyboardType = KeyboardType.Email,
                        isError = uiState.error?.contains("email", ignoreCase = true) == true,
                        enabled = !uiState.isLoading
                    )
                    AuthTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = "Password",
                        placeholder = "Enter password",
                        icon = Icons.Default.Lock,
                        keyboardType = KeyboardType.Password,
                        isPassword = true,
                        passwordVisible = passwordVisible,
                        onPasswordVisibilityChange = { passwordVisible = !passwordVisible },
                        isError = uiState.error?.contains("password", ignoreCase = true) == true,
                        enabled = !uiState.isLoading
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .clickable { rememberMe = !rememberMe },
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Checkbox(
                                checked = rememberMe,
                                onCheckedChange = { rememberMe = it }
                            )
                            Text("Remember me", style = MaterialTheme.typography.labelMedium)
                        }
                        TextButton(onClick = onForgotPassword) {
                            Text(
                                "Forgot password?",
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.SemiBold
                            )
                        }
                    }

                    AuthPrimaryButton(
                        text = "Sign in",
                        loading = uiState.isLoading,
                        loadingText = "Signing in...",
                        onClick = { viewModel.login(email, password) }
                    )
                }

                uiState.error?.let { AuthMessageBanner(text = it, isError = true) }
                uiState.info?.let { AuthMessageBanner(text = it, isError = false) }

                AuthFormCard {
                    Text(
                        text = "Need to verify?",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold
                    )
                    Text(
                        text = "If this account still needs verification, send a code and enter it here.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        AuthSecondaryButton(
                            text = if (uiState.resendCooldownSeconds > 0) {
                                "Email (${uiState.resendCooldownSeconds}s)"
                            } else {
                                "Email code"
                            },
                            onClick = { viewModel.resendVerificationEmail(email, password) },
                            enabled = !uiState.isLoading &&
                                !uiState.isResendingVerification &&
                                uiState.resendCooldownSeconds == 0,
                            loading = uiState.isResendingVerification,
                            modifier = Modifier.weight(1f)
                        )
                        AuthSecondaryButton(
                            text = if (uiState.phoneOtpCooldownSeconds > 0) {
                                "SMS (${uiState.phoneOtpCooldownSeconds}s)"
                            } else {
                                "Phone OTP"
                            },
                            onClick = { viewModel.requestPhoneVerificationOtp(email, password) },
                            enabled = !uiState.isLoading &&
                                !uiState.isRequestingPhoneOtp &&
                                uiState.phoneOtpCooldownSeconds == 0,
                            loading = uiState.isRequestingPhoneOtp,
                            loadingText = "Sending...",
                            modifier = Modifier.weight(1f)
                        )
                    }
                    if (!uiState.maskedPhoneForOtp.isNullOrBlank()) {
                        Text(
                            text = "Latest phone used: ${uiState.maskedPhoneForOtp}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    AuthTextField(
                        value = phoneOtpCode,
                        onValueChange = { input ->
                            phoneOtpCode = input.filter { it.isDigit() }.take(6)
                        },
                        label = "Phone OTP",
                        placeholder = "6-digit code",
                        keyboardType = KeyboardType.Number,
                        enabled = !uiState.isLoading && !uiState.isVerifyingPhoneOtp
                    )
                    AuthSecondaryButton(
                        text = "Verify phone OTP",
                        onClick = { viewModel.verifyPhoneVerificationOtp(email, password, phoneOtpCode) },
                        enabled = !uiState.isLoading &&
                            !uiState.isVerifyingPhoneOtp &&
                            phoneOtpCode.length == 6,
                        loading = uiState.isVerifyingPhoneOtp,
                        loadingText = "Verifying..."
                    )
                }

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onSignUp() }
                        .padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center
                ) {
                    Text(
                        "New here? ",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(
                        "Create account",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary,
                        fontWeight = FontWeight.Bold
                    )
                }

                AuthScreenFooter()
            }
        }
    }
}
