package com.example.volunteersApp.streams

import com.google.firebase.Timestamp
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LiveSessionDateTest {
    @Test
    fun parsesFirestoreAndLegacyDates() {
        val millis = 1_700_000_000_000L
        assertEquals(Date(millis), parseLiveSessionDate(Timestamp(Date(millis))))
        assertEquals(Date(millis), parseLiveSessionDate(Date(millis)))
        assertEquals(Date(millis), parseLiveSessionDate(millis))
        assertEquals(Date(millis), parseLiveSessionDate(1_700_000_000L))
        assertEquals(Date(millis), parseLiveSessionDate("1700000000"))
        assertEquals(Date(millis), parseLiveSessionDate("2023-11-14T22:13:20Z"))
    }

    @Test
    fun ignoresMissingOrInvalidDates() {
        assertNull(parseLiveSessionDate(null))
        assertNull(parseLiveSessionDate("not a date"))
        assertNull(parseLiveSessionDate(0))
    }

    @Test
    fun cardShowsHost() {
        val started = Date(1_700_000_000_000L)
        val ready = Date(1_700_086_400_000L)
        val session = LiveSession(
            hostName = "Example Host",
            startTime = started,
            status = "ENDED",
            archiveStatus = "ready",
            archiveReadyAt = ready,
        )
        assertEquals("Example Host", liveFeedHostLine(session, isOwnStream = false))
        assertEquals("Example Host (you)", liveFeedHostLine(session, isOwnStream = true))
        assertEquals(started, liveSessionDisplayDate(session))
        assertEquals(ready, liveSessionDisplayDate(session.copy(startTime = null)))
        assertNull(liveSessionDisplayDate(LiveSession()))
    }

    @Test
    fun groupsDiscoverAndHostedFeedsByLocalCalendarDate() {
        val zone = ZoneId.of("America/New_York")
        val today = LocalDate.of(2023, 11, 15)
        val lateUtc = Date(Instant.parse("2023-11-15T03:30:00Z").toEpochMilli())
        val morningUtc = Date(Instant.parse("2023-11-15T15:00:00Z").toEpochMilli())
        val previousDay = Date(Instant.parse("2023-11-14T18:00:00Z").toEpochMilli())
        val groups = groupLiveSessionsByDate(
            listOf(
                LiveSession(sessionId = "older", startTime = previousDay, status = "ENDED"),
                LiveSession(sessionId = "undated", status = "ENDED"),
                LiveSession(sessionId = "late", startTime = lateUtc, status = "LIVE"),
                LiveSession(sessionId = "morning", startTime = morningUtc, status = "ENDED"),
            ),
            zone = zone,
        )

        assertEquals(listOf(today, today.minusDays(1), null), groups.map { it.date })
        assertEquals(listOf("morning"), groups[0].sessions.map { it.sessionId })
        assertEquals(listOf("late", "older"), groups[1].sessions.map { it.sessionId })
        assertEquals(listOf("undated"), groups[2].sessions.map { it.sessionId })
        assertEquals("Today", liveSessionDateHeading(groups[0].date, today = today, locale = Locale.US))
        assertEquals("Yesterday", liveSessionDateHeading(groups[1].date, today = today, locale = Locale.US))
        assertEquals("Date unavailable", liveSessionDateHeading(groups[2].date, today = today, locale = Locale.US))
        assertEquals(
            "Nov 13, 2023",
            liveSessionDateHeading(LocalDate.of(2023, 11, 13), today = today, locale = Locale.US),
        )
    }
}
