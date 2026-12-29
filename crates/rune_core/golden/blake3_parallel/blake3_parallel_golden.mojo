from rune_core.blake3.mod import ChunkState, Hasher
from rune_core.blake3.parallel import update_batches_parallel, BATCH_LEN


def official_input(length: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(length):
        out.append(UInt8(i % 251))
    return out^


def slice(data: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(data[i])
    return out^


def emit_case(prefix_chunks: Int, batches: Int, tail_len: Int, workers: Int):
    var prefix_len = prefix_chunks * 1024
    var batch_len = batches * BATCH_LEN
    var data = official_input(prefix_len + batch_len + tail_len)

    var h = Hasher()
    h.update(slice(data, 0, prefix_len))
    var chunk_cv = h.chunk_state.output(False)
    var total_chunks = h.chunk_state.chunk_counter + 1
    h._add_chunk_cv(chunk_cv^, total_chunks)
    h.chunk_state = ChunkState(total_chunks)

    update_batches_parallel(h, slice(data, prefix_len, prefix_len + batch_len), batches, workers)
    h.update(slice(data, prefix_len + batch_len, prefix_len + batch_len + tail_len))
    print("case", prefix_chunks, batches, tail_len, h.finalize().to_hex())


def main():
    emit_case(1, 2, 1, 2)
    emit_case(15, 65, 3085, 4)
