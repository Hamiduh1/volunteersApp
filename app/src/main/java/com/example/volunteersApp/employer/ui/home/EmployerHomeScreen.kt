package com.example.volunteersApp.employer.ui.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Assignment
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Business
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material.icons.filled.Work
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

@Composable
fun EmployerHomeScreen(
    viewModel: EmployerHomeViewModel,
    onPostJob: () -> Unit,
    onViewJobs: () -> Unit,
    onViewApplications: () -> Unit,
    onManageProfile: () -> Unit,
    onGoLive: () -> Unit,
    vertexViewModel: VertexViewModel = viewModel()
) {
    val uiState by viewModel.uiState.collectAsState()
    val aiResponse by vertexViewModel.generatedResponse.collectAsState()
    var showAiResponse by remember { mutableStateOf(false) }
    var pendingAiQuery by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        viewModel.refresh()
    }

    LaunchedEffect(aiResponse) {
        if (pendingAiQuery && aiResponse != null) {
            showAiResponse = true
            pendingAiQuery = false
        }
    }

    if (showAiResponse) {
        AiResponseDialog(
            generatedText = aiResponse.orEmpty(),
            onDismiss = {
                showAiResponse = false
                vertexViewModel.clearResponse()
            }
        )
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(RoleHubBackground),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            RoleHubHero(
                eyebrow = uiState.welcomeMessage,
                title = "Employer Command Center",
                subtitle = "Publish opportunities, review applicants, and keep your hiring loop moving clearly.",
                badge = if (uiState.isLoading) "Refreshing" else "Active",
                employerTone = true,
                stats = listOf(
                    Triple("Jobs", uiState.jobCount.toString(), Icons.Default.Work),
                    Triple("Open", uiState.openJobCount.toString(), Icons.Default.Assignment),
                    Triple("Pending", uiState.pendingApplicationCount.toString(), Icons.Default.Groups),
                    Triple("Approved", uiState.approvedApplicationCount.toString(), Icons.Default.Person)
                )
            )
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                RoleHubMetric("Jobs Posted", uiState.jobCount.toString(), Icons.Default.Work, Color(0xFF17385C), Modifier.weight(1f))
                RoleHubMetric("Open Jobs", uiState.openJobCount.toString(), Icons.Default.Assignment, Color(0xFF146988), Modifier.weight(1f))
            }
        }
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                RoleHubMetric("Applicants", uiState.applicationCount.toString(), Icons.Default.Groups, Color(0xFF0F766E), Modifier.weight(1f))
                RoleHubMetric("Pending", uiState.pendingApplicationCount.toString(), Icons.Default.Person, Color(0xFFB45309), Modifier.weight(1f))
            }
        }

        item {
            RoleHubCard {
                Text("Workspace", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    RoleHubWorkspaceButton("Jobs", Icons.Default.Work, Color(0xFF17385C), onViewJobs, Modifier.weight(1f))
                    RoleHubWorkspaceButton("Requests", Icons.Default.Groups, Color(0xFF0F766E), onViewApplications, Modifier.weight(1f))
                    RoleHubWorkspaceButton("Profile", Icons.Default.Business, Color(0xFF2563EB), onManageProfile, Modifier.weight(1f))
                }
            }
        }

        item {
            RoleHubCard {
                Text("Quick actions", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                RoleHubActionRow(
                    title = "Post New Opportunity",
                    subtitle = "Publish a live opportunity with a future date.",
                    icon = Icons.Default.Add,
                    tint = Color(0xFF17385C),
                    onClick = onPostJob
                )
                RoleHubActionRow(
                    title = "Manage Posted Jobs",
                    subtitle = "Edit, close, or archive posted opportunities.",
                    icon = Icons.Default.Assignment,
                    tint = Color(0xFF146988),
                    onClick = onViewJobs
                )
                RoleHubActionRow(
                    title = "Review Applications",
                    subtitle = "Pending, viewed, and waitlisted applicants.",
                    icon = Icons.Default.Groups,
                    tint = Color(0xFF0F766E),
                    onClick = onViewApplications
                )
                RoleHubActionRow(
                    title = "Go Live Now",
                    subtitle = "Engage with your community in real time.",
                    icon = Icons.Default.Videocam,
                    tint = Color(0xFFB42318),
                    onClick = onGoLive
                )
                RoleHubActionRow(
                    title = "Organization Profile",
                    subtitle = "Update details and contact info.",
                    icon = Icons.Default.Business,
                    tint = Color(0xFF2563EB),
                    onClick = onManageProfile
                )
                RoleHubActionRow(
                    title = "Get AI-Powered Insights",
                    subtitle = "Two practical recommendations for this hiring loop.",
                    icon = Icons.Default.AutoAwesome,
                    tint = Color(0xFF4F46E5),
                    onClick = {
                        pendingAiQuery = true
                        vertexViewModel.generate(
                            buildString {
                                append("Create a short manager dashboard insight using the following:\n")
                                append("Jobs posted: ${uiState.jobCount}\n")
                                append("Open jobs: ${uiState.openJobCount}\n")
                                append("Applications: ${uiState.applicationCount}\n")
                                append("Pending: ${uiState.pendingApplicationCount}\n")
                                append("Create two practical recommendations for improving volunteer conversion.")
                            }
                        )
                    }
                )
            }
        }
    }
}
