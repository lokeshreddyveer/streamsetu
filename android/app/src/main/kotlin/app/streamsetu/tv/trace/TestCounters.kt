package app.streamsetu.tv.trace

/**
 * Counts for the automated tests (how many times a poster was drawn again, per title), read back through the test command receiver. Only used when [TestHooks.on];
 * in a test build counting runs from launch (a test resets it before each scenario); nothing is kept between runs of the app.
 */
object TestCounters {
    @Volatile var collecting = TestHooks.on          // from launch in a test build, so the first drawing of a screen is counted (which posters are on it)
    private val counts = HashMap<String, Int>()

    fun bump(key: String) { if (collecting) synchronized(counts) { counts[key] = (counts[key] ?: 0) + 1 } }
    fun reset() = synchronized(counts) { counts.clear() }
    fun snapshot(): Map<String, Int> = synchronized(counts) { HashMap(counts) }
}
