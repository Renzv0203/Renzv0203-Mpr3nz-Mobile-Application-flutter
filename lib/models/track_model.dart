class TrackModel {
  final String title;
  final String artist;
  final String path;
  final String? uri;
  final Duration duration;

  const TrackModel({
    required this.title,
    required this.artist,
    required this.path,
    this.uri,
    required this.duration,
  });

  String get formattedDuration {
    final totalSeconds = duration.inSeconds;
    if (totalSeconds <= 0) return '0:00';
    final minutes = (totalSeconds ~/ 60).toString();
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}