/// The name written in every graph file, so a file from another tool is
/// refused instead of misread.
const graphFormatName = 'yueming_dihuang.graph';

/// The graph file version this build writes. Older versions are migrated on
/// load; a newer version is refused with a message (stage 1a).
const graphFormatVersion = 1;
