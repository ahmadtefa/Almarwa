/// Shown under «عن البرنامج». The build passes the commit with --dart-define=GIT_COMMIT=<short sha>; without it the label says «تجريبي».
const String kAppVersion = '0.1.0';
const String kGitCommit = String.fromEnvironment('GIT_COMMIT', defaultValue: '');
const String kBuildLabel = kGitCommit == '' ? 'الإصدار $kAppVersion (بيلد تجريبي)' : 'الإصدار $kAppVersion، نسخة $kGitCommit';
