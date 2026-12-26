package app.streamsetu.core.playback

/**
 * How a skip looks while it lands (the Mac's `SeekSmoothing` and `PlayerLoaderTiming`).
 *
 * While a seek is landing the shown position is its target: the bar and the time move the moment the person presses, the engine's older position is not shown
 * over it, and a second skip counts from it (three presses of +10 go 30 seconds). The loader appears for a short wait (a skip, a brief refill) only once it
 * has lasted past [LOADER_DELAY_MS], so it does not flash on every skip; starting a title or retrying shows it at once.
 */
object SeekSmoothing {
    /** The longest the target is shown in place of the engine's position (a slow network seek then shows the real place). */
    const val HOLD_MS = 2_500L
    const val LOADER_DELAY_MS = 600L

    /** The engine is close enough to the target to show its own position again. */
    fun arrived(reportedMs: Long, targetMs: Long): Boolean = reportedMs >= targetMs - 750 && reportedMs <= targetMs + 2_000

    /** Where a relative skip counts from: the seek still landing, else the current position. */
    fun base(positionMs: Long, pendingTargetMs: Long?): Long = pendingTargetMs ?: positionMs

    /** What a player's loader does when the state changes: show at once, hide, or show only if the wait lasts ([LOADER_DELAY_MS]). */
    enum class Loader { SHOW, HIDE, AFTER_DELAY }

    fun loader(from: PlaybackState?, to: PlaybackState, shown: Boolean): Loader = when {
        to == PlaybackState.Resolving || to is PlaybackState.Retrying -> Loader.SHOW
        to != PlaybackState.Buffering -> Loader.HIDE
        // a refill right after a loader that was up (starting, retrying, a long wait) keeps it up, so it never blinks off and on
        from == PlaybackState.Resolving || from is PlaybackState.Retrying || (shown && from == PlaybackState.Buffering) -> Loader.SHOW
        else -> Loader.AFTER_DELAY
    }
}
