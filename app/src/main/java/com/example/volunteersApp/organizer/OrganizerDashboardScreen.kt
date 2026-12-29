package com.example.volunteersApp.organizer

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountBalanceWallet
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AssignmentInd
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.Insights
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.volunteersApp.VertexViewModel
import com.example.volunteersApp.ui.shared.AiResponseDialog
import com.example.volunteersApp.ui.shared.RoleHubActionRow
import com.example.volunteersApp.ui.shared.RoleHubBackground
import com.example.volunteersApp.ui.shared.RoleHubCard
import com.example.volunteersApp.ui.shared.RoleHubHero
import com.example.volunteersApp.ui.shared.RoleHubMetric
import com.example.volunteersApp.ui.shared.RoleHubWorkspaceButton

data class OrganizerDashboardUiState(
    val organizerName: String? = null,
    val canGoLive: Boolean = false,
    val isLoading: Boolean = false,
    val error: String? = null,
    val eventCount: Int = 0,
    val totalVolunteers: Int = 0,
    val settlementLabel: String = "$0.00"
)

@Composable
fun OrganizerDashboardScreen(
    onNavigate: (String) -> Unit,
    viewModel: OrganizerDashboardViewModel = viewModel(),
    vertexViewModel: VertexViewModel
) {
    val uiState by viewModel.uiState.collectAsState()
    val aiResponse by vertexViewModel.generatedResponse.collectAsState()
    var showAiResponseDialog by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        viewModel.refresh()
    }

    LaunchedEffect(aiResponse) {
        if (aiResponse != null) {
            showAiResponseDialog = true
        }
    }

    if (showAiResponseDialog) {
        AiResponseDialog(
            generatedText = aiResponse.orEmpty(),
            onDismiss = {
                showAiResponseDialog = false
                vertexViewModel.clearResponse()
            }
        )
    }

    val displayName = uiState.organizerName?.trim().orEmpty().ifBlank { "Organizer" }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(RoleHubBackground),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            RoleHubHero(
                eyebrow = displayName,
                title = "Organizer Control Center",
                subtitle = "Plan events, manage applications, and track provider-backed organizer settlements.",
                badge = if (uiState.canGoLive) "Live Ready" else null,
                stats = listOf(
                    Triple("Events", uiState.eventCount.toString(), Icons.Default.Event),
                    Triple("Volunteers", uiState.totalVolunteers.toString(), Icons.Default.AssignmentInd),
                    Triple("Settlements", uiState.settlementLabel, Icons.Default.AccountBalanceWallet)
                )
            )
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                RoleHubMetric("Events", uiState.eventCount.toString(), Icons.Default.Event, Color(0xFF1F5E82), Modifier.weight(1f))
                RoleHubMetric("Volunteers", uiState.totalVolunteers.toString(), Icons.Default.AssignmentInd, Color(0xFF0F766E), Modifier.weight(1f))
                RoleHubMetric("Settlements", uiState.settlementLabel, Icons.Default.AccountBalanceWallet, Color(0xFFB45309), Modifier.weight(1f))
            }
        }

        item {
            RoleHubCard {
                Text("Workspace", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    RoleHubWorkspaceButton("Events", Icons.Default.Event, Color(0xFF1F5E82), { onNavigate("hosted_events") }, Modifier.weight(1f))
                    RoleHubWorkspaceButton("Requests", Icons.Default.AssignmentInd, Color(0xFF0F766E), { onNavigate("requests") }, Modifier.weight(1f))
                    RoleHubWorkspaceButton("Summary", Icons.Default.Insights, Color(0xFF7C3AED), { onNavigate("summary") }, Modifier.weight(1f))
                }
            }
        }

        item {
            RoleHubCard {
                Text("Quick actions", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                RoleHubActionRow(
                    title = "Create New Event",
                    subtitle = "Publish a live event with a future date.",
                    icon = Icons.Default.Add,
                    tint = Color(0xFF1F5E82),
                    onClick = { onNavigate("create_event") }
                )
                RoleHubActionRow(
                    title = "Manage Events",
                    subtitle = "Create, edit, close entries, and stream accepted guests.",
                    icon = Icons.Default.Event,
                    tint = Color(0xFF146988),
                    onClick = { onNavigate("hosted_events") }
                )
                RoleHubActionRow(
                    title = "Review Applications",
                    subtitle = "All, pending, approved, and rejected.",
                    icon = Icons.Default.AssignmentInd,
                    tint = Color(0xFF0F766E),
                    onClick = { onNavigate("requests") }
                )
                RoleHubActionRow(
                    title = "Event Summary",
                    subtitle = "Track applications, approvals, capacity, and settled event earnings.",
                    icon = Icons.Default.Insights,
                    tint = Color(0xFF7C3AED),
                    onClick = { onNavigate("summary") }
                )
                RoleHubActionRow(
                    title = "Settlement Mirror",
                    subtitle = "Review provider-backed organizer settlements.",
                    icon = Icons.Default.AccountBalanceWallet,
                    tint = Color(0xFFB45309),
                    onClick = { onNavigate("organizer_wallet") }
                )
                RoleHubActionRow(
                    title = "Organizer Profile",
                    subtitle = "Keep hosting details current.",
                    icon = Icons.Default.Person,
                    tint = Color(0xFF2563EB),
                    onClick = { onNavigate("org_profile") }
                )
                if (uiState.canGoLive) {
                    RoleHubActionRow(
                        title = "Live Studio",
                        subtitle = "Go live publicly or stream an event to its accepted guests.",
                        icon = Icons.Default.Videocam,
                        tint = Color(0xFFB42318),
                        onClick = { onNavigate("live") }
                    )
                }
                RoleHubActionRow(
                    title = "Get AI-Powered Insights",
                    subtitle = "A short summary of progress and one next step.",
                    icon = Icons.Default.AutoAwesome,
                    tint = Color(0xFF4F46E5),
                    onClick = {
                        vertexViewModel.generate(
                            """
                            Generate a short, encouraging summary for an event organizer.
                            Here are their current stats:
                            - Total Events: ${uiState.eventCount}
                            - Total Volunteers: ${uiState.totalVolunteers}
                            - Settled earnings: ${uiState.settlementLabel}

                            Give one positive piece of feedback and one suggestion for what to do next.
                            Keep it under 50 words.
                            """.trimIndent()
                        )
                    }
                )
            }
        }
    }
}
