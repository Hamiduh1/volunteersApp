package com.example.volunteersApp.streams

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Date
import java.util.Locale

internal data class LiveSessionDateGroup(
    val date: LocalDate?,
    val sessions: List<LiveSession>,
)

internal fun liveSessionDisplayDate(session: LiveSession): Date? =
    session.startTime ?: session.createdAt ?: session.endedAt ?: session.endTime ?: session.archiveReadyAt

internal fun liveSessionLocalDate(
    session: LiveSession,
    zone: ZoneId = ZoneId.systemDefault(),
): LocalDate? = liveSessionDisplayDate(session)?.let { Instant.ofEpochMilli(it.time).atZone(zone).toLocalDate() }

internal fun groupLiveSessionsByDate(
    sessions: List<LiveSession>,
    zone: ZoneId = ZoneId.systemDefault(),
): List<LiveSessionDateGroup> = sessions
    .groupBy { session -> liveSessionLocalDate(session, zone) }
    .entries
    .sortedWith(
        compareBy<Map.Entry<LocalDate?, List<LiveSession>>> { it.key == null }
            .thenByDescending { it.key },
    )
    .map { (date, grouped) ->
        LiveSessionDateGroup(
            date = date,
            sessions = grouped.sortedWith(
                compareByDescending<LiveSession> { liveSessionDisplayDate(it)?.time ?: Long.MIN_VALUE }
                    .thenBy { it.sessionId },
            ),
        )
    }

internal fun liveSessionDateHeading(
    date: LocalDate?,
    today: LocalDate = LocalDate.now(),
    locale: Locale = Locale.getDefault(),
): String = when (date) {
    null -> "Date unavailable"
    today -> "Today"
    today.minusDays(1) -> "Yesterday"
    else -> DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).format(date)
}
