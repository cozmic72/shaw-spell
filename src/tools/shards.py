"""Reader for the data repo's sharded JSON files.

data/shards/{stem}.{_,a-z}.json — 27 shards per stem, partitioned by lowercased
first initial of the key ('_' = non-alphabetic), each a plain JSON dict with the
same record shape as the historical unsharded file. Keys never collide across
shards, so loading is a straight union.
"""

import json
from pathlib import Path

SHARD_INITIALS = '_abcdefghijklmnopqrstuvwxyz'


def load_shards(shards_dir, stem):
    """The merged dict for a stem's full shard set. Raises FileNotFoundError
    unless every shard is present — a partial set means broken data, and the
    build must stop rather than ship a silently truncated artifact."""
    shards_dir = Path(shards_dir)
    paths = [shards_dir / f'{stem}.{initial}.json' for initial in SHARD_INITIALS]
    missing = [path.name for path in paths if not path.exists()]
    if missing:
        raise FileNotFoundError(
            f"stem {stem!r} is missing {len(missing)} of {len(paths)} shards "
            f"in {shards_dir}: {', '.join(missing)}")
    merged = {}
    for path in paths:
        with open(path, encoding='utf-8') as f:
            merged.update(json.load(f))
    return merged
