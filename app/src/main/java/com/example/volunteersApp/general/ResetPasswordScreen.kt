package com.example.volunteersApp.general

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ResetPasswordScreen(
    viewModel: ResetPasswordViewModel,
    onBackToLogin: () -> Unit
) {
    val uiState by viewModel.uiState.collectAsState()
    var newPasswordVisible by rememberSaveable { mutableStateOf(false) }
    var confirmPasswordVisible by rememberSaveable { mutableStateOf(false) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Reset password", fontWeight = FontWeight.SemiBold) },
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
                    title = "Choose a new password",
                    subtitle = "Paste the reset link, verify it, then set a new password."
                )

                AuthFormCard {
                    Text(
                        text = "Reset link",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold
                    )
                    AuthTextField(
                        value = uiState.linkInput,
                        onValueChange = viewModel::onLinkInputChange,
                        label = "Paste reset link",
                        placeholder = "https://.../__/auth/action?...",
                        enabled = !uiState.isSubmitting && !uiState.resetSuccess,
                        singleLine = false,
                        minLines = 2
                    )
                    AuthPrimaryButton(
                        text = "Verify reset link",
                        loading = uiState.isVerifyingCode,
                        loadingText = "Verifying...",
                        enabled = !uiState.isSubmitting && !uiState.resetSuccess,
                        onClick = viewModel::verifyFromCurrentInput
                    )
                }

                if (uiState.isCodeValid) {
                    AuthFormCard {
                        Text(
                            text = uiState.accountEmail?.let { "Account: $it" } ?: "Reset link verified",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold
                        )
                        AuthTextField(
                            value = uiState.newPassword,
                            onValueChange = viewModel::onNewPasswordChange,
                            label = "New password",
                            placeholder = "At least 6 characters",
                            icon = Icons.Default.Lock,
                            keyboardType = androidx.compose.ui.text.input.KeyboardType.Password,
                            isPassword = true,
                            passwordVisible = newPasswordVisible,
                            onPasswordVisibilityChange = { newPasswordVisible = !newPasswordVisible },
                            enabled = !uiState.isSubmitting && !uiState.resetSuccess
                        )
                        AuthTextField(
                            value = uiState.confirmPassword,
                            onValueChange = viewModel::onConfirmPasswordChange,
                            label = "Confirm new password",
                            icon = Icons.Default.Lock,
                            keyboardType = androidx.compose.ui.text.input.KeyboardType.Password,
                            isPassword = true,
                            passwordVisible = confirmPasswordVisible,
                            onPasswordVisibilityChange = { confirmPasswordVisible = !confirmPasswordVisible },
                            enabled = !uiState.isSubmitting && !uiState.resetSuccess
                        )
                        AuthPrimaryButton(
                            text = "Update password",
                            loading = uiState.isSubmitting,
                            loadingText = "Updating...",
                            enabled = !uiState.resetSuccess,
                            onClick = viewModel::submitNewPassword
                        )
                    }
                }

                uiState.error?.takeIf { it.isNotBlank() }?.let { AuthMessageBanner(text = it, isError = true) }
                uiState.info?.takeIf { it.isNotBlank() }?.let { AuthMessageBanner(text = it, isError = false) }

                TextButton(onClick = onBackToLogin) {
                    Text(if (uiState.resetSuccess) "Continue to sign in" else "Back to sign in")
                }

                AuthScreenFooter()
            }
        }
    }
}
