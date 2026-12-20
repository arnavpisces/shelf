package io.shelf.tv

import android.net.Uri
import androidx.media3.common.ParserException
import androidx.media3.extractor.*
import androidx.media3.extractor.mkv.MatroskaExtractor
import java.io.EOFException

/** Preserve Media3's default sniffing, subtitle handling and adaptive-stream factories. */
internal class ShelfExtractors(private val metric: (String) -> Unit) :
    ForwardingExtractorsFactory(DefaultExtractorsFactory()) {
    override fun createExtractors() = protect(super.createExtractors())
    override fun createExtractors(uri: Uri, responseHeaders: Map<String,List<String>>) =
        protect(super.createExtractors(uri,responseHeaders))

    private fun protect(all: Array<Extractor>): Array<Extractor> {
        for (i in all.indices) {
            val original = all[i]
            if (original is MatroskaExtractor) all[i] = RecoveringMkv(original,metric)
        }
        return all
    }
}

/**
 * A damaged cluster header after a range seek used to kill the entire player.
 * Ask the loader for the exact range again before skipping anything. Once samples
 * have been emitted, never replay them into the same decoder queues.
 */
private class RecoveringMkv(delegate: Extractor, private val metric: (String) -> Unit) :
    ForwardingExtractor(delegate) {
    private var chunks: ChunkIndex? = null
    private var requested = -1L
    private var retries = 0
    private var skips = 0
    private var firstRead = false
    private val signature = ByteArray(4)

    override fun init(output: ExtractorOutput) {
        super.init(object : ForwardingExtractorOutput(output) {
            override fun seekMap(map: SeekMap) {
                chunks = (map as? ChunkIndexProvider)?.chunkIndex
                super.seekMap(map)
            }
        })
    }

    override fun seek(position: Long, timeUs: Long) {
        requested = position
        retries = 0
        skips = 0
        firstRead = position > 0
        super.seek(position,timeUs)
    }

    override fun read(input: ExtractorInput, seekPosition: PositionHolder): Int {
        val index = chunks
        if (index == null || requested <= 0 || index.length == 0) return super.read(input,seekPosition)
        val start = input.position
        val landing = firstRead && start == requested
        try {
            // User seeks point to the start of a Cluster. Internal seeks to read
            // metadata and the index can legitimately start inside an element.
            if (landing) {
                input.peekFully(signature,0,4)
                input.resetPeekPosition()
                if (signature[0] != 0x1f.toByte() || signature[1] != 0x43.toByte() ||
                    signature[2] != 0xb6.toByte() || signature[3] != 0x75.toByte()) {
                    throw ParserException.createForMalformedContainer("Invalid MKV seek boundary",null)
                }
            }
            val result = super.read(input,seekPosition)
            firstRead = false
            return result
        } catch (e: java.io.IOException) {
            if (e !is EOFException && (e !is ParserException || !e.contentIsMalformed)) throw e
            val offsets = index.offsets
            val hit = offsets.binarySearch(start)
            val before = if (hit >= 0) hit else -hit-2
            if (before !in offsets.indices) throw e
            val next = when {
                landing && hit >= 0 && retries == 0 -> {
                    retries++
                    metric("mkv retry range")
                    hit
                }
                skips < 2 && before+1 < index.length -> {
                    val n = before+1
                    if (offsets[n] <= start || index.timesUs[n] - index.timesUs[before] !in 0L..15_000_000L ||
                        (input.length >= 0 && offsets[n] >= input.length)) throw e
                    skips++
                    metric("mkv skip cluster")
                    n
                }
                else -> throw e
            }
            requested = offsets[next]
            firstRead = true
            super.seek(requested,index.timesUs[next])
            seekPosition.position = requested
            return Extractor.RESULT_SEEK
        }
    }
}
