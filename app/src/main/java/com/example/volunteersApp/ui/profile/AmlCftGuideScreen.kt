package com.example.volunteersApp.ui.profile

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Gavel
import androidx.compose.material.icons.filled.GppGood
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material.icons.filled.HowToReg
import androidx.compose.material.icons.filled.Payments
import androidx.compose.material.icons.filled.Public
import androidx.compose.material.icons.filled.School
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
fun AmlCftGuideScreen() {
    val document = remember { softSolutionsAmlCftDocument() }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        HeroCard(document)
        NoticeCard(document.notice)
        SnapshotCard(document.snapshotItems)
        document.sections.forEach { section ->
            SectionCard(section)
        }
        Spacer(modifier = Modifier.height(12.dp))
    }
}

@Composable
private fun HeroCard(document: AmlCftDocument) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(24.dp),
        elevation = CardDefaults.cardElevation(defaultElevation = 6.dp),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent)
    ) {
        Box(
            modifier = Modifier
                .background(
                    Brush.linearGradient(
                        colors = listOf(
                            Color(0xFF123053),
                            Color(0xFF1F5E82),
                            Color(0xFF2196B3)
                        )
                    )
                )
                .padding(18.dp)
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    text = "AML/CFT Questionnaire",
                    style = MaterialTheme.typography.labelLarge,
                    color = Color.White.copy(alpha = 0.9f)
                )
                Text(
                    text = document.title,
                    style = MaterialTheme.typography.headlineSmall,
                    fontWeight = FontWeight.Bold,
                    color = Color.White
                )
                Text(
                    text = document.subtitle,
                    style = MaterialTheme.typography.bodyMedium,
                    color = Color.White.copy(alpha = 0.9f)
                )
            }

            Surface(
                modifier = Modifier.align(Alignment.TopEnd),
                shape = RoundedCornerShape(999.dp),
                color = Color.White.copy(alpha = 0.16f)
            ) {
                Text(
                    text = "${document.sections.size} Sections",
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    style = MaterialTheme.typography.labelMedium,
                    color = Color.White,
                    fontWeight = FontWeight.SemiBold
                )
            }
        }
    }
}

@Composable
private fun NoticeCard(notice: String) {
    QuestionnaireCard(tint = Color(0xFF1E88E5)) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Icon(
                imageVector = Icons.Default.GppGood,
                contentDescription = null,
                tint = Color(0xFF1E88E5)
            )
            Text(
                text = "User-facing compliance overview",
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = Color(0xFF1E88E5)
            )
        }
        SelectionContainer {
            Text(
                text = notice,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun SnapshotCard(items: List<AmlSnapshotItem>) {
    QuestionnaireCard(tint = Color(0xFF3949AB)) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Icon(
                imageVector = Icons.Default.Gavel,
                contentDescription = null,
                tint = Color(0xFF3949AB)
            )
            Text(
                text = "Entity Snapshot",
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = Color(0xFF3949AB)
            )
        }

        items.forEach { item ->
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = item.label,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                SelectionContainer {
                    Text(
                        text = item.value,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                }
            }
        }
    }
}

@Composable
private fun SectionCard(section: AmlSection) {
    QuestionnaireCard(tint = section.tint) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(CircleShape)
                    .background(section.tint.copy(alpha = 0.12f)),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = section.icon,
                    contentDescription = null,
                    tint = section.tint,
                    modifier = Modifier.size(18.dp)
                )
            }
            Text(
                text = section.title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = section.tint
            )
        }

        section.summary?.let { summary ->
            Text(
                text = summary,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        section.items.forEachIndexed { index, item ->
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = item.question,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface
                )
                SelectionContainer {
                    Text(
                        text = item.answer,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }

            if (index != section.items.lastIndex) {
                Spacer(modifier = Modifier.height(2.dp))
                Surface(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(1.dp),
                    color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.8f)
                ) {}
                Spacer(modifier = Modifier.height(2.dp))
            }
        }
    }
}

@Composable
private fun QuestionnaireCard(
    tint: Color,
    content: @Composable ColumnScope.() -> Unit
) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .border(
                width = 1.dp,
                color = tint.copy(alpha = 0.14f),
                shape = RoundedCornerShape(18.dp)
            ),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        elevation = CardDefaults.cardElevation(defaultElevation = 2.dp)
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            content = content
        )
    }
}

private data class AmlCftDocument(
    val title: String,
    val subtitle: String,
    val notice: String,
    val snapshotItems: List<AmlSnapshotItem>,
    val sections: List<AmlSection>
)

private data class AmlSnapshotItem(
    val label: String,
    val value: String
)

private data class AmlSection(
    val title: String,
    val summary: String?,
    val icon: ImageVector,
    val tint: Color,
    val items: List<AmlQuestion>
)

private data class AmlQuestion(
    val question: String,
    val answer: String
)

private fun softSolutionsAmlCftDocument(): AmlCftDocument {
    return AmlCftDocument(
        title = "SoftSolutions Technologies LLC",
        subtitle = "Structured AML/CFT, sanctions, KYC, and monitoring answers for users, partners, and reviewers who need a plain-language compliance overview.",
        notice = "SoftSolutions Technologies LLC is a software platform, not a licensed money services business. Regulated financial services, formal KYC, transaction reporting, and other licensed obligations are carried out by approved payment partners where required.",
        snapshotItems = listOf(
            AmlSnapshotItem("Full legal name", "SoftSolutions Technologies LLC"),
            AmlSnapshotItem("Registered address", "2656 Natalia Drive, Columbus, Ohio, USA"),
            AmlSnapshotItem("Primary business address", "Same as the registered address."),
            AmlSnapshotItem("Date of incorporation", "March 28, 2025"),
            AmlSnapshotItem("Ultimate beneficial owner", "Hamiduh Mulindwa (100% ownership, Managing Member)")
        ),
        sections = listOf(
            AmlSection(
                title = "Corporate Structure",
                summary = "Core entity and ownership answers from the questionnaire.",
                icon = Icons.Default.Groups,
                tint = Color(0xFF3949AB),
                items = listOf(
                    AmlQuestion(
                        question = "Is the entity or a related entity duly licensed?",
                        answer = "No. SoftSolutions Technologies LLC is not a licensed money services business. It operates as a software platform and relies on licensed partners for regulated financial services."
                    ),
                    AmlQuestion(
                        question = "Can a license copy be provided?",
                        answer = "No license copy is provided because SoftSolutions Technologies LLC is not licensed as an MSB."
                    ),
                    AmlQuestion(
                        question = "What is the shareholding structure and ultimate beneficial ownership?",
                        answer = "SoftSolutions Technologies LLC is a single-member LLC. The ultimate beneficial owner is Hamiduh Mulindwa, who holds 100% ownership and serves as Managing Member."
                    )
                )
            ),
            AmlSection(
                title = "AML, CTF & Sanctions Programme",
                summary = "How the platform handles screening, governance, and internal controls.",
                icon = Icons.Default.GppGood,
                tint = Color(0xFF1E88E5),
                items = listOf(
                    AmlQuestion(
                        question = "Does the entity have an AML, CTF, and sanctions programme?",
                        answer = "Yes. SoftSolutions Technologies LLC maintains an internal AML/CFT and sanctions policy. Operational screening support is provided through ClearSanction Ltd."
                    ),
                    AmlQuestion(
                        question = "Is there an appointed MLRO or equivalent compliance lead?",
                        answer = "Compliance oversight is currently handled internally by senior management. A dedicated MLRO will be appointed as the company scales."
                    ),
                    AmlQuestion(
                        question = "Are adverse media, sanctions, and PEP screening performed?",
                        answer = "Yes. Screening is performed using ClearSanction datasets and tools for sanctions, politically exposed persons, and adverse media checks."
                    ),
                    AmlQuestion(
                        question = "How is beneficial ownership recorded?",
                        answer = "Beneficial ownership is documented internally. SoftSolutions Technologies LLC is a single-member LLC with Hamiduh Mulindwa as 100% owner."
                    ),
                    AmlQuestion(
                        question = "How are CDD, EDD, and transaction monitoring handled?",
                        answer = "SoftSolutions collects basic onboarding information and applies internal review logic. Formal regulated CDD, EDD, and transaction monitoring obligations are handled by licensed payment partners where required."
                    ),
                    AmlQuestion(
                        question = "Is there independent testing or periodic review?",
                        answer = "Internal reviews are performed periodically. External independent review will be expanded as the company grows."
                    ),
                    AmlQuestion(
                        question = "Is a risk assessment maintained?",
                        answer = "Yes. SoftSolutions maintains an internal risk assessment covering product, customer, behavioral, geographic, and operational risks."
                    ),
                    AmlQuestion(
                        question = "How are suspicious activity reporting and training handled?",
                        answer = "Potentially suspicious matters are reviewed internally and escalated to licensed partners when required. Internal staff receive training on data handling, security, and compliance responsibilities."
                    ),
                    AmlQuestion(
                        question = "Is the policy approved annually by management?",
                        answer = "Yes. SoftSolutions Technologies LLC reviews and approves its AML, CTF, and sanctions policy annually through senior management."
                    ),
                    AmlQuestion(
                        question = "Are third parties used for programme components?",
                        answer = "Yes. ClearSanction Ltd supports sanctions, PEP, and adverse media screening by aggregating global screening data and returning results through API and bulk screening tools. SoftSolutions remains responsible for interpreting those results and meeting its obligations."
                    )
                )
            ),
            AmlSection(
                title = "Policies & Procedures",
                summary = "Documented controls that support prevention, detection, and escalation.",
                icon = Icons.Default.Description,
                tint = Color(0xFF00897B),
                items = listOf(
                    AmlQuestion(
                        question = "Are documented policies and procedures in place to prevent money laundering, terrorist financing, and sanctions violations?",
                        answer = "Yes. SoftSolutions maintains internal AML/CFT and sanctions policies, with screening support from ClearSanction."
                    ),
                    AmlQuestion(
                        question = "How are anonymous or fictitious accounts prevented?",
                        answer = "SoftSolutions applies onboarding validation, restrictions on high-risk or disposable email domains, and monitoring for suspicious usage patterns. Screening support from ClearSanction helps reinforce these controls."
                    ),
                    AmlQuestion(
                        question = "Does the entity provide services to shell banks?",
                        answer = "No. SoftSolutions does not provide services to shell banks and does not knowingly establish relationships with such entities."
                    ),
                    AmlQuestion(
                        question = "How are PEPs, family members, and close associates addressed?",
                        answer = "SoftSolutions uses ClearSanction PEP datasets to identify and assess politically exposed persons, including family members and close associates. Final risk decisions remain with SoftSolutions."
                    ),
                    AmlQuestion(
                        question = "What is the screening process for sanctions, PEPs, and adverse media?",
                        answer = "Customer or entity details such as name, date of birth, nationality, and business information are screened against aggregated sanctions lists, PEP datasets, and adverse media sources. SoftSolutions reviews the results and determines the next action."
                    ),
                    AmlQuestion(
                        question = "Is there a defined risk tolerance statement or similar boundary document?",
                        answer = "Yes. Internal risk management policies cover data integrity, platform uptime, user behavior, security, and compliance-related boundaries."
                    )
                )
            ),
            AmlSection(
                title = "KYC, CDD & EDD",
                summary = "How onboarding data is collected and how regulated due diligence is split between the platform and partners.",
                icon = Icons.Default.HowToReg,
                tint = Color(0xFF43A047),
                items = listOf(
                    AmlQuestion(
                        question = "Does the entity verify customer identities?",
                        answer = "SoftSolutions collects basic customer information during onboarding. Formal identity verification is performed by licensed payment partners."
                    ),
                    AmlQuestion(
                        question = "What information is gathered and retained during due diligence?",
                        answer = "SoftSolutions collects customer identification details, expected activity, nature of business or employment, ownership structure, product usage, and the purpose and nature of the relationship."
                    ),
                    AmlQuestion(
                        question = "How are source of funds and source of wealth handled?",
                        answer = "Detailed source-of-funds and source-of-wealth verification is performed by licensed payment partners when required."
                    ),
                    AmlQuestion(
                        question = "Are ultimate beneficial owners and directors identified and verified?",
                        answer = "Yes. For SoftSolutions Technologies LLC, the ultimate beneficial owner is Hamiduh Mulindwa, and ownership has been verified internally through corporate formation documents."
                    ),
                    AmlQuestion(
                        question = "Do customers receive a risk classification?",
                        answer = "SoftSolutions applies an internal risk-based approach informed by sanctions, PEP, and adverse media screening results. Formal regulated risk classification is handled by licensed partners."
                    ),
                    AmlQuestion(
                        question = "Is there a risk-based approach to PEP screening and escalation?",
                        answer = "Yes. Potential matches identified through ClearSanction are reviewed internally and escalated when required to licensed payment partners."
                    ),
                    AmlQuestion(
                        question = "Are KYC reviews renewed on a defined periodic cycle?",
                        answer = "Formal KYC renewals and periodic review schedules are handled by licensed payment partners. SoftSolutions performs internal reviews based on platform activity and screening results."
                    ),
                    AmlQuestion(
                        question = "Which categories of customers or industries are restricted or subject to enhanced review?",
                        answer = "SoftSolutions applies internal restrictions to high-risk users, suspicious activity patterns, and sanctions or PEP-related matches, while regulated EDD requirements are enforced by licensed payment partners."
                    )
                )
            ),
            AmlSection(
                title = "Monitoring & Reporting",
                summary = "How unusual behavior is detected, reviewed, and escalated.",
                icon = Icons.Default.Payments,
                tint = Color(0xFFFB8C00),
                items = listOf(
                    AmlQuestion(
                        question = "Does the entity maintain risk-based monitoring for suspicious activity?",
                        answer = "Yes. SoftSolutions maintains internal monitoring processes for unusual or suspicious platform activity."
                    ),
                    AmlQuestion(
                        question = "How are transactions or user activity monitored?",
                        answer = "Monitoring uses internal platform logic, automated alerts, and behavioral review. Regulated transaction monitoring is also performed by payment partners."
                    ),
                    AmlQuestion(
                        question = "What is reviewed manually?",
                        answer = "SoftSolutions manually reviews cases flagged through sanctions or PEP screening and unusual platform behavior patterns."
                    ),
                    AmlQuestion(
                        question = "Is the entity directly subject to suspicious transaction reporting obligations?",
                        answer = "No. SoftSolutions is not a regulated MSB, so regulated suspicious transaction reporting obligations are fulfilled by licensed payment partners. Relevant cases are escalated to those partners when needed."
                    ),
                    AmlQuestion(
                        question = "Are there procedures to review and escalate matters identified through monitoring?",
                        answer = "Yes. SoftSolutions maintains internal review and escalation processes for unusual activity and coordinates with licensed partners where regulated action is required."
                    )
                )
            ),
            AmlSection(
                title = "Sanctions Controls",
                summary = "Management-approved sanctions controls and ongoing screening coverage.",
                icon = Icons.Default.Public,
                tint = Color(0xFFE53935),
                items = listOf(
                    AmlQuestion(
                        question = "Is there a sanctions policy approved by management?",
                        answer = "Yes. SoftSolutions maintains sanctions screening controls and policies supported by ClearSanction data and reviewed by management."
                    ),
                    AmlQuestion(
                        question = "Are customers and beneficial owners screened during onboarding and regularly thereafter?",
                        answer = "Yes. Individuals and entities are screened during onboarding and periodically thereafter using ClearSanction's sanctions and PEP datasets."
                    ),
                    AmlQuestion(
                        question = "Which sanctions lists are used?",
                        answer = "SoftSolutions relies on ClearSanction's aggregated data, which includes UN, OFAC, OFSI, EU, other international watchlists, and PEP datasets."
                    ),
                    AmlQuestion(
                        question = "Does the entity have a physical presence in comprehensively sanctioned jurisdictions?",
                        answer = "No. SoftSolutions does not maintain branches, subsidiaries, or representative offices in comprehensively sanctioned jurisdictions."
                    )
                )
            ),
            AmlSection(
                title = "Training & Education",
                summary = "How staff and internal operators are prepared to handle compliance-related responsibilities.",
                icon = Icons.Default.School,
                tint = Color(0xFF8E24AA),
                items = listOf(
                    AmlQuestion(
                        question = "Is AML/CFT training provided?",
                        answer = "Yes. Relevant staff receive internal training on sanctions screening, data handling, security, and compliance responsibilities."
                    ),
                    AmlQuestion(
                        question = "Who is covered by training?",
                        answer = "Internal personnel and other relevant workers are covered as appropriate for their responsibilities. Formal regulated AML/CFT training obligations are fulfilled by licensed partners where applicable."
                    )
                )
            ),
            AmlSection(
                title = "Audit & Review",
                summary = "Ongoing internal review and the role of licensed partners in regulated oversight.",
                icon = Icons.Default.CheckCircle,
                tint = Color(0xFF26A69A),
                items = listOf(
                    AmlQuestion(
                        question = "Is there an internal audit, testing function, or independent review process?",
                        answer = "SoftSolutions conducts internal reviews of compliance processes, platform activity, and screening workflows. Independent regulatory AML audits are not required for SoftSolutions because it is not a regulated MSB. Licensed payment partners conduct regulated audits and oversight where applicable."
                    )
                )
            )
        )
    )
}
