package com.example.volunteersApp.general

import android.content.Context
import androidx.compose.animation.AnimatedVisibility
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
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Business
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Phone
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberDatePickerState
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.example.volunteersApp.ui.shared.SearchableGlobalCountryDropdown
import com.example.volunteersApp.wallet.globalCountries
import com.example.volunteersApp.wallet.globalCountryDialCode
import java.text.SimpleDateFormat
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SignUpScreen(
    viewModel: SignUpViewModel,
    onNavigateBack: () -> Unit,
    onSignUpSuccess: () -> Unit
) {
    val context = LocalContext.current
    val rolePrefs = remember(context) {
        context.getSharedPreferences("auth_preferences", Context.MODE_PRIVATE)
    }
    val uiState by viewModel.uiState.collectAsState()
    val scrollState = rememberScrollState()

    var currentStep by rememberSaveable { mutableStateOf(1) }
    var selectedRole by rememberSaveable { mutableStateOf("volunteer") }
    var roleDropdownExpanded by remember { mutableStateOf(false) }
    var username by rememberSaveable { mutableStateOf("") }
    var email by rememberSaveable { mutableStateOf("") }
    var selectedCountry by rememberSaveable { mutableStateOf("United States") }
    var phone by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var confirmPassword by remember { mutableStateOf("") }
    var companyName by rememberSaveable { mutableStateOf("") }
    var passwordVisible by remember { mutableStateOf(false) }

    val countryList = remember { globalCountries() }
    val selectedDialCode = remember(selectedCountry) { globalCountryDialCode(selectedCountry) }
    val primarySignUpRoles = remember {
        listOf(
            "Volunteer" to "volunteer",
            "Organizer" to "organizer",
            "Employer" to "employer"
        )
    }
    val selectedRoleLabel =
        primarySignUpRoles.firstOrNull { it.second == selectedRole }?.first ?: "Volunteer"

    LaunchedEffect(Unit) {
        val savedRole = rolePrefs.getString("last_selected_role", null)
        if (savedRole != null && primarySignUpRoles.any { it.second == savedRole }) {
            selectedRole = savedRole
        }
    }

    LaunchedEffect(selectedRole) {
        rolePrefs.edit().putString("last_selected_role", selectedRole).apply()
    }

    LaunchedEffect(uiState.signUpSuccess) {
        if (uiState.signUpSuccess) {
            onSignUpSuccess()
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Create account", fontWeight = FontWeight.SemiBold) },
                navigationIcon = {
                    IconButton(
                        onClick = {
                            if (currentStep == 2) {
                                currentStep = 1
                            } else {
                                onNavigateBack()
                            }
                        }
                    ) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.surface
                )
            )
        },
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
                    .verticalScroll(scrollState)
                    .imePadding()
                    .padding(AuthScreenPadding),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                AuthHeroPanel(
                    title = "Create account",
                    subtitle = when (selectedRole) {
                        "volunteer" -> "Join as a volunteer and start helping locally."
                        "organizer" -> "Set up events and grow your community."
                        else -> "Post opportunities and manage candidates."
                    }
                )

                Text(
                    text = if (currentStep == 1) "Step 1 of 2 · Account type" else "Step 2 of 2 · Profile",
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.fillMaxWidth()
                )

                if (currentStep == 1) {
                    AuthFormCard {
                        Text(
                            text = "Choose how you want to use the app.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        ExposedDropdownMenuBox(
                            expanded = roleDropdownExpanded,
                            onExpandedChange = { roleDropdownExpanded = !roleDropdownExpanded },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            OutlinedTextField(
                                value = selectedRoleLabel,
                                onValueChange = {},
                                readOnly = true,
                                label = { Text("Account type") },
                                trailingIcon = {
                                    ExposedDropdownMenuDefaults.TrailingIcon(expanded = roleDropdownExpanded)
                                },
                                modifier = Modifier
                                    .menuAnchor(
                                        type = ExposedDropdownMenuAnchorType.PrimaryNotEditable,
                                        enabled = true
                                    )
                                    .fillMaxWidth(),
                                shape = AuthFieldShape,
                                colors = OutlinedTextFieldDefaults.colors(
                                    focusedBorderColor = MaterialTheme.colorScheme.primary,
                                    unfocusedBorderColor = MaterialTheme.colorScheme.outlineVariant
                                )
                            )
                            ExposedDropdownMenu(
                                expanded = roleDropdownExpanded,
                                onDismissRequest = { roleDropdownExpanded = false }
                            ) {
                                primarySignUpRoles.forEach { (label, roleValue) ->
                                    DropdownMenuItem(
                                        text = { Text(label) },
                                        onClick = {
                                            selectedRole = roleValue
                                            roleDropdownExpanded = false
                                        }
                                    )
                                }
                            }
                        }
                        AuthPrimaryButton(text = "Continue", onClick = { currentStep = 2 })
                    }
                } else {
                    AuthFormCard {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                text = selectedRoleLabel,
                                style = MaterialTheme.typography.labelLarge,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.weight(1f)
                            )
                            TextButton(onClick = { currentStep = 1 }) {
                                Text("Change")
                            }
                        }

                        AuthTextField(
                            value = username,
                            onValueChange = { username = it },
                            label = "Full name",
                            placeholder = "Your full name",
                            icon = Icons.Default.Person,
                            enabled = !uiState.isLoading
                        )
                        AuthTextField(
                            value = email,
                            onValueChange = { email = it },
                            label = "Email",
                            placeholder = "your.email@example.com",
                            icon = Icons.Default.Email,
                            keyboardType = KeyboardType.Email,
                            enabled = !uiState.isLoading
                        )
                        SearchableGlobalCountryDropdown(
                            selectedCountry = selectedCountry,
                            countries = countryList,
                            onCountrySelected = { selectedCountry = it },
                            enabled = !uiState.isLoading,
                            modifier = Modifier.fillMaxWidth()
                        )
                        AuthTextField(
                            value = phone,
                            onValueChange = { phone = it },
                            label = "Phone",
                            placeholder = if (selectedDialCode.isBlank()) {
                                "Include country code"
                            } else {
                                "123-456-7890"
                            },
                            icon = Icons.Default.Phone,
                            prefix = selectedDialCode,
                            keyboardType = KeyboardType.Phone,
                            enabled = !uiState.isLoading
                        )

                        AnimatedVisibility(visible = selectedRole in listOf("organizer", "employer")) {
                            AuthTextField(
                                value = companyName,
                                onValueChange = { companyName = it },
                                label = if (selectedRole == "organizer") "Organization" else "Company",
                                placeholder = "Organization or company name",
                                icon = Icons.Default.Business,
                                enabled = !uiState.isLoading
                            )
                        }

                        AnimatedVisibility(visible = selectedRole == "volunteer") {
                            AgeVerificationCard(
                                selectedDate = uiState.selectedBirthDate,
                                onDateClick = { viewModel.onToggleDatePicker(true) }
                            )
                        }

                        AuthTextField(
                            value = password,
                            onValueChange = { password = it },
                            label = "Password",
                            placeholder = "8+ characters",
                            icon = Icons.Default.Lock,
                            keyboardType = KeyboardType.Password,
                            isPassword = true,
                            passwordVisible = passwordVisible,
                            onPasswordVisibilityChange = { passwordVisible = !passwordVisible },
                            enabled = !uiState.isLoading
                        )
                        AuthTextField(
                            value = confirmPassword,
                            onValueChange = { confirmPassword = it },
                            label = "Confirm password",
                            placeholder = "Re-enter password",
                            icon = Icons.Default.Lock,
                            keyboardType = KeyboardType.Password,
                            isPassword = true,
                            passwordVisible = passwordVisible,
                            onPasswordVisibilityChange = { passwordVisible = !passwordVisible },
                            enabled = !uiState.isLoading
                        )

                        uiState.error?.let { AuthMessageBanner(text = it, isError = true) }

                        AuthPrimaryButton(
                            text = "Create account",
                            loading = uiState.isLoading,
                            loadingText = "Creating account...",
                            onClick = {
                                val normalizedPhone = phone.trim()
                                val fullPhone = when {
                                    normalizedPhone.startsWith("+") -> normalizedPhone
                                    selectedDialCode.isNotBlank() -> "$selectedDialCode$normalizedPhone"
                                    else -> normalizedPhone
                                }
                                viewModel.signUp(
                                    username = username,
                                    email = email,
                                    phone = fullPhone,
                                    password = password,
                                    confirmPassword = confirmPassword,
                                    userType = selectedRole,
                                    country = selectedCountry,
                                    companyName = companyName.takeIf { selectedRole != "volunteer" } ?: ""
                                )
                            }
                        )
                    }
                }

                AuthScreenFooter()
            }
        }
    }

    if (uiState.showDatePicker) {
        val datePickerState = rememberDatePickerState(
            initialSelectedDateMillis = uiState.selectedBirthDate ?: System.currentTimeMillis()
        )
        DatePickerDialog(
            onDismissRequest = { viewModel.onToggleDatePicker(false) },
            confirmButton = {
                TextButton(
                    onClick = {
                        datePickerState.selectedDateMillis?.let(viewModel::onBirthDateSelected)
                            ?: viewModel.onToggleDatePicker(false)
                    }
                ) {
                    Text("Confirm")
                }
            },
            dismissButton = {
                TextButton(onClick = { viewModel.onToggleDatePicker(false) }) {
                    Text("Cancel")
                }
            }
        ) {
            DatePicker(state = datePickerState)
        }
    }
}

@Composable
private fun AgeVerificationCard(
    selectedDate: Long?,
    onDateClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onDateClick() }
            .padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Icon(
            Icons.Default.CalendarMonth,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary
        )
        Column(modifier = Modifier.weight(1f)) {
            Text(
                "Date of birth · 18+ required",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            val dateText = selectedDate?.let {
                SimpleDateFormat("MMM dd, yyyy", Locale.getDefault()).format(java.util.Date(it))
            } ?: "Select your birthdate"
            Text(dateText, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
        }
        Text(
            "Select",
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.primary,
            fontWeight = FontWeight.SemiBold
        )
    }
}
