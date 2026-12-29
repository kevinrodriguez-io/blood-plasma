package blood.pulse.ui

import blood.pulse.*

/**
 * First-class Kotlin / Jetpack Compose screen backed by Blood Plasma's `PulseBoardStore`.
 * Drop directly into an Android or Compose Multiplatform project with `pulse_jni.c` in `jniLibs`.
 */
class PulseViewModel(boardName: String = "Pulse Mobile") : AutoCloseable {
    val store: PulseBoardStore = PulseBoardStore(PulseBoard.create(boardName))

    fun previewBadge(title: String, urgency: UInt, impact: UInt): String = try {
        formatBadge(title, urgency, impact)
    } catch (e: PulseError.EmptyTitle) {
        "Title cannot be empty"
    } catch (e: PulseError.InvalidPriority) {
        "Priority out of bounds (${e.urgency}/${e.impact})"
    }

    fun submitTask(title: String, urgency: UInt, impact: UInt): TaskItem =
        store.addTask(title, urgency, impact)

    fun computeTelemetry(samples: List<MetricSample>): Double =
        summarizeSamples(samples)

    override fun close() = store.close()
}
