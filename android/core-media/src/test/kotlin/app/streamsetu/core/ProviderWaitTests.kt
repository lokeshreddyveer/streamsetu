package app.streamsetu.core

import app.streamsetu.core.playback.providerWaitMs
import org.junit.Assert.assertEquals
import org.junit.Test

/** TD-56: only a playlist that allows one connection waits for its last stream to close; any other switches at once. */
class ProviderWaitTests {
    @Test fun aPlaylistWithMoreConnectionsNeverWaits() {
        assertEquals(0L, providerWaitMs(strict = false, closedAt = 10_000, now = 10_100))
        assertEquals(0L, providerWaitMs(strict = false, closedAt = null, now = 10_100))
    }

    @Test fun aOneConnectionPlaylistWaitsTheRestOfThreeAndAHalfSeconds() {
        assertEquals(3_400L, providerWaitMs(strict = true, closedAt = 10_000, now = 10_100))
        assertEquals(0L, providerWaitMs(strict = true, closedAt = 10_000, now = 14_000))          // long enough ago
        assertEquals(0L, providerWaitMs(strict = true, closedAt = null, now = 10_000_000))        // nothing was open
    }
}
