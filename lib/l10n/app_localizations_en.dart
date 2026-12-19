// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Ametsuyu Files';

  @override
  String get actionCancel => 'Cancel';

  @override
  String get actionDelete => 'Delete';

  @override
  String get actionCopy => 'Copy';

  @override
  String get actionRetry => 'Retry';

  @override
  String get actionRename => 'Rename';

  @override
  String get actionDownload => 'Download';

  @override
  String get actionCreate => 'Create';

  @override
  String get actionShare => 'Share';

  @override
  String get actionMove => 'Move';

  @override
  String get actionDone => 'Done';

  @override
  String get actionDetails => 'Details';

  @override
  String get actionOpenWith => 'Open with…';

  @override
  String get actionPause => 'Pause';

  @override
  String get actionResume => 'Resume';

  @override
  String get actionLock => 'Lock';

  @override
  String get actionSignOut => 'Sign out';

  @override
  String get actionSignOutForget => 'Sign out & forget';

  @override
  String get actionSkip => 'Skip';

  @override
  String get actionKeepBoth => 'Keep both';

  @override
  String get actionOverwrite => 'Overwrite';

  @override
  String get actionContinue => 'Continue';

  @override
  String get loginTitle => 'Sign in to your server.';

  @override
  String get loginServerTypeLabel => 'Server type';

  @override
  String get loginServerTypeQuantum => 'Quantum';

  @override
  String get loginServerTypeOpenCloud => 'OpenCloud';

  @override
  String get loginServerUrlLabel => 'Server URL';

  @override
  String get loginServerUrlHint => 'https://files.example.com';

  @override
  String get loginUsernameLabel => 'Username';

  @override
  String get loginPasswordLabel => 'Password';

  @override
  String get loginBrowser => 'Sign in with OpenCloud';

  @override
  String get loginBrowserHint =>
      'Enter your username and password in your browser. If your server supports email sign-in, you can use your email address.';

  @override
  String get loginBrowserError =>
      'Couldn’t sign in with OpenCloud. Check the server address and app registration, or use an app token.';

  @override
  String get loginUseAppToken => 'Use an app token';

  @override
  String get loginUseBrowser => 'Use browser sign-in';

  @override
  String get loginAppTokenLabel => 'App token';

  @override
  String get loginAppTokenHint =>
      'In OpenCloud, open Manage account and select App Tokens.';

  @override
  String get loginValidationRequired => 'Required';

  @override
  String get loginValidationHttpsOnly =>
      'Enter an HTTPS address without credentials, a query, or a fragment.';

  @override
  String get loginRemember => 'Remember me';

  @override
  String get loginRememberHint =>
      'Save my login and skip app unlock on this device.';

  @override
  String get lockStaySignedIn => 'Stay signed in';

  @override
  String get lockStaySignedInHint =>
      'Skip app unlock next time I open Ametsuyu Files.';

  @override
  String get loginContinue => 'Continue';

  @override
  String get loginShowPassword => 'Show password';

  @override
  String get loginHidePassword => 'Hide password';

  @override
  String get loginShowAppToken => 'Show app token';

  @override
  String get loginHideAppToken => 'Hide app token';

  @override
  String get lockTitle => 'Ametsuyu Files is locked';

  @override
  String get lockUnlock => 'Unlock';

  @override
  String get lockUseDifferentServer => 'Forget current account';

  @override
  String get sourceSelectTitle => 'Choose a drive';

  @override
  String get sourceSelectSpaceTitle => 'Choose a space';

  @override
  String get switchDrive => 'Switch drive';

  @override
  String get addDrive => 'Add drive';

  @override
  String get renameConnection => 'Rename connection';

  @override
  String get connectionName => 'Connection name';

  @override
  String get duplicateConnection => 'Choose a different connection name.';

  @override
  String get connectionRenameFailed =>
      'Can’t save the connection name. Try again.';

  @override
  String get driveSignInFailed =>
      'Can’t open this account. Check your server URL, sign-in details, and drive access.';

  @override
  String get driveChangeFailed => 'Can’t switch accounts. Try again.';

  @override
  String get driveActiveTransfers =>
      'Finish or cancel your transfers before you switch accounts.';

  @override
  String get driveAlreadySaved =>
      'You already saved this account. Choose it from Switch drive.';

  @override
  String get driveUnavailable =>
      'This drive is no longer available. Use Add drive to check your access.';

  @override
  String get driveRememberHint =>
      'Reopen this account and drive when I start the app.';

  @override
  String lockWithUser(String username) {
    return 'Lock ($username)';
  }

  @override
  String get breadcrumbsRoot => 'Files';

  @override
  String get invalidFileName =>
      'Enter a file or folder name without path separators or control characters.';

  @override
  String get skippedPaths =>
      'Some items have invalid paths and can’t be shown.';

  @override
  String get myFiles => 'My files';

  @override
  String get searchFiles => 'Search files';

  @override
  String get listView => 'List view';

  @override
  String get gridView => 'Grid view';

  @override
  String get linksTab => 'Links';

  @override
  String itemActions(String name) {
    return 'Actions for $name';
  }

  @override
  String get emptyFolderHint => 'Tap + to upload files or create a folder.';

  @override
  String get browserUpTooltip => 'Up';

  @override
  String get browserSearchTooltip => 'Search';

  @override
  String get browserSortTooltip => 'Sort';

  @override
  String get browserRefreshTooltip => 'Refresh';

  @override
  String get browserMoreOptionsTooltip => 'More options';

  @override
  String get sortName => 'Name';

  @override
  String get sortSize => 'Size';

  @override
  String get sortDateModified => 'Date modified';

  @override
  String get browserMenuDownloadFolder => 'Download folder';

  @override
  String get browserEmptyFolder => 'This folder is empty';

  @override
  String browserSelectedCount(int count) {
    return '$count selected';
  }

  @override
  String get browserExitSelectionTooltip => 'Exit selection';

  @override
  String get browserSelectAll => 'Select all';

  @override
  String get browserDeselectAll => 'Deselect all';

  @override
  String get browserDownloadAsZip => 'Download as zip';

  @override
  String get browserShareLink => 'Share link';

  @override
  String get browserSaveDownloadTo => 'Save download to';

  @override
  String get browserAppStorageDefault => 'App storage (default)';

  @override
  String get browserChangeFolder => 'Change folder…';

  @override
  String browserDownloadsSaveTo(String path) {
    return 'Downloads will save to $path';
  }

  @override
  String browserDownloadingItem(String name) {
    return 'Downloading $name…';
  }

  @override
  String browserOpeningItem(String name) {
    return 'Opening $name…';
  }

  @override
  String browserNoAppToOpen(String name) {
    return 'No app installed can open $name.';
  }

  @override
  String browserCouldNotOpen(String name, String error) {
    return 'Could not open $name: $error';
  }

  @override
  String get browserNewNameLabel => 'New name';

  @override
  String browserRenameFailed(String error) {
    return 'Rename failed: $error';
  }

  @override
  String browserDeleteItemTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String get browserDeleteFolderWarning =>
      'This deletes the folder and everything in it.';

  @override
  String get browserDeleteFileWarning => 'This cannot be undone.';

  @override
  String browserDeleteFailed(String error) {
    return 'Delete failed: $error';
  }

  @override
  String browserDeleteCountTitle(int count) {
    return 'Delete $count item(s)?';
  }

  @override
  String get browserDeleteSelectedWarning =>
      'Selected files and folders (with their contents) will be permanently deleted. This cannot be undone.';

  @override
  String browserDeleteFailedFor(int count, String failures) {
    return 'Delete failed for $count item(s):\n$failures';
  }

  @override
  String browserDownloadingCountZip(int count) {
    return 'Downloading $count item(s) as zip…';
  }

  @override
  String get browserMoveTo => 'Move to';

  @override
  String get browserCopyTo => 'Copy to';

  @override
  String get browserMoveHere => 'Move here';

  @override
  String get browserCopyHere => 'Copy here';

  @override
  String get browserVerbMoved => 'Moved';

  @override
  String get browserVerbCopied => 'Copied';

  @override
  String browserBatchFailedSummary(String verb, int succeeded, int skipped,
      int failedCount, String failures) {
    return '$verb $succeeded, skipped $skipped; $failedCount failed:\n$failures';
  }

  @override
  String browserBatchCancelledSummary(String verb, int succeeded, int skipped) {
    return 'Cancelled; $verb $succeeded, skipped $skipped';
  }

  @override
  String browserBatchDoneSummary(
      String verb, int succeeded, String skippedSuffix) {
    return '$verb $succeeded item(s)$skippedSuffix';
  }

  @override
  String browserSkippedSuffix(int count) {
    return ', skipped $count';
  }

  @override
  String get conflictTitle => 'Already exists';

  @override
  String conflictBody(String name) {
    return '\"$name\" already exists in the destination.';
  }

  @override
  String get conflictApplyToAll => 'Apply to all remaining';

  @override
  String get errorSessionExpiredDownload =>
      'Cannot download: session expired. Sign in again.';

  @override
  String get errorSessionExpiredOpen =>
      'Cannot open: session expired. Sign in again.';

  @override
  String get errorSessionExpiredUpload =>
      'Cannot upload: session expired. Sign in again.';

  @override
  String transfersRetryFailed(String error) {
    return 'Could not retry: $error';
  }

  @override
  String get errorSessionExpiredRetry =>
      'Cannot retry: session expired. Sign in again.';

  @override
  String get errorSessionExpiredShare =>
      'Cannot share: session expired. Sign in again.';

  @override
  String browserFolderUploadFailed(String error) {
    return 'Folder upload failed: $error';
  }

  @override
  String browserNoFilesFoundIn(String name) {
    return 'No files found in \"$name\"';
  }

  @override
  String browserUploadingCountFrom(int count, String name) {
    return 'Uploading $count file(s) from \"$name\"…';
  }

  @override
  String browserFolderUploadUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files could not be read',
      one: '1 file could not be read',
    );
    return '$_temp0';
  }

  @override
  String browserUploadingCount(int count) {
    return 'Uploading $count file(s)…';
  }

  @override
  String browserSkippedCount(int count) {
    return 'skipped $count';
  }

  @override
  String get browserNothingToUpload => 'Nothing to upload';

  @override
  String get browserOnlyFilesUpload => 'Only files can be uploaded';

  @override
  String browserUploadCountTo(int count) {
    return 'Upload $count file(s) to';
  }

  @override
  String get browserUploadHere => 'Upload here';

  @override
  String get browserNewFolder => 'New folder';

  @override
  String get browserFolderNameLabel => 'Folder name';

  @override
  String browserCouldNotCreateFolder(String error) {
    return 'Could not create folder: $error';
  }

  @override
  String get browserUploadFiles => 'Upload files';

  @override
  String get browserUploadFilesSubtitle => 'Select one or more files';

  @override
  String get browserUploadFolder => 'Upload folder';

  @override
  String get browserUploadFolderSubtitle =>
      'Uploads the folder and its contents';

  @override
  String get batchMoveIntoSelfError =>
      'Can\'t move a folder into itself or a subfolder';

  @override
  String get destinationChooseFolder => 'Choose folder';

  @override
  String get destinationNoSubfolders => 'No subfolders here';

  @override
  String destinationNoSubfoldersHidden(int count) {
    return 'No subfolders ($count file(s) hidden)';
  }

  @override
  String get errorCopied => 'Error copied';

  @override
  String get errorCopyAction => 'COPY';

  @override
  String get fileDetailsUnknown => 'Unknown';

  @override
  String get fileDetailsCopied => 'Copied';

  @override
  String get fileDetailsPath => 'Path';

  @override
  String get fileDetailsSize => 'Size';

  @override
  String get fileDetailsModified => 'Modified';

  @override
  String get fileDetailsType => 'Type';

  @override
  String get fileDetailsSha256 => 'sha256';

  @override
  String get fileDetailsChecksumEmpty => '(empty)';

  @override
  String get fileDetailsComputing => 'Computing…';

  @override
  String get fileDetailsComputeChecksum => 'Compute checksum (sha256)';

  @override
  String fileDetailsChecksumFailed(String error) {
    return 'Checksum failed: $error';
  }

  @override
  String galleryTitle(int position, int total, String name) {
    return '$position / $total  ·  $name';
  }

  @override
  String searchHint(String name) {
    return 'Search in $name…';
  }

  @override
  String get searchClearTooltip => 'Clear';

  @override
  String get searchFolderOnly =>
      'Server search unavailable. Showing matches in this folder only.';

  @override
  String get searchTypeToSearch => 'Type to search this folder';

  @override
  String searchKeepTyping(int min) {
    return 'Keep typing (at least $min characters)';
  }

  @override
  String searchNoResults(String query) {
    return 'No results for \"$query\"';
  }

  @override
  String shareCouldNotCreate(String error) {
    return 'Could not create share: $error';
  }

  @override
  String get sharePasswordProtected => 'Password protected';

  @override
  String get shareNoPassword => 'No password';

  @override
  String get shareLinkCopied => 'Link copied';

  @override
  String get shareDialogPasswordLabel => 'Password (optional)';

  @override
  String get shareDialogExpiresLabel => 'Expires';

  @override
  String get shareOpenCloudExpiry =>
      'Links expire at 23:59:59 UTC on the selected date.';

  @override
  String get shareDialogExpiryLabel => 'Expiry';

  @override
  String get shareDialogPositiveNumber => 'Enter a positive number';

  @override
  String get shareDialogCreateLink => 'Create link';

  @override
  String shareSendCopy(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Send $count files',
      one: 'Send file',
    );
    return '$_temp0';
  }

  @override
  String get shareSendCopySubtitle => 'Share a copy through another app';

  @override
  String get shareSendFoldersUnsupported => 'Folders can\'t be sent as files';

  @override
  String get shareLinkSubtitle => 'Create a public link on the server';

  @override
  String get shareLinkSelectOne => 'Select a single item to share a link';

  @override
  String sharePreparingCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Preparing $count files…',
      one: 'Preparing file…',
    );
    return '$_temp0';
  }

  @override
  String shareCouldNotSend(String error) {
    return 'Could not send: $error';
  }

  @override
  String get shareLargeTitle => 'Send large files?';

  @override
  String shareLargeBody(String size) {
    return '$size will be downloaded to your device before sharing.';
  }

  @override
  String get sharesTitle => 'Shared links';

  @override
  String get sharesDeleteTitle => 'Delete share link?';

  @override
  String sharesDeleteBody(String path) {
    return 'The public link for \"$path\" will stop working. This cannot be undone.';
  }

  @override
  String sharesCouldNotDelete(String error) {
    return 'Could not delete share: $error';
  }

  @override
  String get sharesEmpty => 'No shared links yet';

  @override
  String get sharesEmptyHint =>
      'Use “Share link” on a file or folder to create one.';

  @override
  String get sharesActionsTooltip => 'Share actions';

  @override
  String get sharesCopyLink => 'Copy link';

  @override
  String get healthTab => 'Health';

  @override
  String get healthTitle => 'NAS health';

  @override
  String get healthEmpty => 'Monitor your NAS';

  @override
  String get healthSetup => 'Connect monitor';

  @override
  String get healthSetupHint =>
      'Check drives, CPU, and memory with a private NAS monitor. Ask your server administrator for its HTTPS address and read-only token. File browsing works without it.';

  @override
  String get healthSettings => 'Monitor settings';

  @override
  String get healthAddress => 'Monitor HTTPS address';

  @override
  String get healthKey => 'Read-only token';

  @override
  String get healthSecretHint =>
      'Use a dedicated monitor token. Never enter an administrator password or a FileBrowser token.';

  @override
  String get healthTemporary => 'This connection lasts until you sign out.';

  @override
  String get healthSave => 'Connect';

  @override
  String get healthDisconnect => 'Disconnect';

  @override
  String get healthValidation =>
      'Enter an HTTPS address and a valid read-only token with at least 32 characters.';

  @override
  String get healthDenied =>
      'The monitor rejected this token. Check your connection settings.';

  @override
  String get healthUnavailable =>
      'Can’t reach the monitor. Check your private network and try again.';

  @override
  String get healthInvalid => 'The monitor returned an unsupported report.';

  @override
  String get healthStorage => 'Can’t access your saved monitor settings.';

  @override
  String get healthStale => 'Out of date';

  @override
  String get healthUnknown => 'Unavailable';

  @override
  String get healthPartial => 'Some drive readings are unavailable.';

  @override
  String get healthNoDrives => 'No physical drive readings available.';

  @override
  String get healthDrives => 'Physical drives';

  @override
  String get healthPools => 'ZFS pools';

  @override
  String get poolOnline => 'Online';

  @override
  String get poolDegraded => 'Degraded';

  @override
  String get poolFaulted => 'Faulted';

  @override
  String get poolRemoved => 'Removed';

  @override
  String get poolOffline => 'Offline';

  @override
  String get poolSuspended => 'Suspended';

  @override
  String get poolAvailable => 'Available';

  @override
  String get poolInUse => 'In use';

  @override
  String get poolCheck => 'Check pool';

  @override
  String get poolState => 'Pool state';

  @override
  String get poolFree => 'Free space';

  @override
  String get poolFragmentation => 'Fragmentation';

  @override
  String get poolErrors => 'Pool errors';

  @override
  String get poolDataErrors => 'Data errors';

  @override
  String get poolReadErrors => 'Read errors';

  @override
  String get poolWriteErrors => 'Write errors';

  @override
  String get poolChecksumErrors => 'Checksum errors';

  @override
  String get poolScrub => 'Scrub';

  @override
  String get poolResilver => 'Resilver';

  @override
  String get poolLastScan => 'Last scan';

  @override
  String get poolScanning => 'In progress';

  @override
  String get poolPaused => 'Paused';

  @override
  String get poolFinished => 'Completed';

  @override
  String get poolCanceled => 'Canceled';

  @override
  String get poolExamined => 'Scanned';

  @override
  String get poolRepaired => 'Repaired';

  @override
  String get poolResilvered => 'Resilvered';

  @override
  String get poolScanErrors => 'Scan errors';

  @override
  String get poolStarted => 'Started';

  @override
  String get poolEnded => 'Ended';

  @override
  String get poolMembers => 'Pool devices';

  @override
  String get poolMirror => 'Mirror';

  @override
  String get poolCache => 'Cache';

  @override
  String get poolSpare => 'Spare';

  @override
  String get poolLog => 'Log';

  @override
  String get poolSpecial => 'Special';

  @override
  String get poolDedup => 'Deduplication';

  @override
  String get poolData => 'Data';

  @override
  String poolDeviceErrors(String read, String write, String checksum) {
    return 'Read $read · Write $write · Checksum $checksum';
  }

  @override
  String poolSlowIos(String count) {
    return 'Slow operations $count';
  }

  @override
  String get healthAbout => 'About this NAS';

  @override
  String get healthCpu => 'CPU';

  @override
  String get healthRam => 'RAM';

  @override
  String get healthOs => 'Operating system';

  @override
  String get healthUptime => 'Uptime';

  @override
  String get healthHardware => 'Hardware';

  @override
  String get healthProcessor => 'Processor';

  @override
  String get healthModel => 'Model';

  @override
  String get healthRole => 'Role';

  @override
  String get healthCapacity => 'Capacity';

  @override
  String get healthTemperature => 'Temperature';

  @override
  String get healthTemp => 'Temp';

  @override
  String get healthSystem => 'System';

  @override
  String get healthHottestDrive => 'Hottest drive';

  @override
  String get healthNormal => 'Normal';

  @override
  String get healthWarm => 'Warm';

  @override
  String get healthHot => 'Hot';

  @override
  String get healthHours => 'Power-on hours';

  @override
  String healthHourCount(String hours) {
    return '$hours h';
  }

  @override
  String healthDayCount(int days) {
    final intl.NumberFormat daysNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String daysString = daysNumberFormat.format(days);

    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$daysString days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String healthDurationHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours hours',
      one: '1 hour',
    );
    return '$_temp0';
  }

  @override
  String get healthDiagnostics => 'Diagnostics';

  @override
  String get healthErrors => 'Logged errors';

  @override
  String get healthSelfTest => 'Last self-test';

  @override
  String get healthWear => 'Endurance used';

  @override
  String get healthReallocated => 'Reallocated sectors';

  @override
  String get healthPending => 'Pending sectors';

  @override
  String get healthUncorrectable => 'Offline uncorrectable';

  @override
  String get healthCrc => 'CRC errors';

  @override
  String get healthDefects => 'Grown defects';

  @override
  String get healthSmart => 'SMART';

  @override
  String get healthWarning => 'Check drive';

  @override
  String get healthFailed => 'SMART failed';

  @override
  String get healthPassed => 'SMART passed';

  @override
  String get healthNoSmart => 'SMART unavailable';

  @override
  String healthUpdated(String time) {
    return 'Updated $time';
  }

  @override
  String healthCores(String used, String total) {
    return '$used of $total\nlogical CPUs';
  }

  @override
  String healthRamUsage(String used, String total) {
    return '$used used\n$total total';
  }

  @override
  String healthMemory(String used, String total) {
    return '$used of $total';
  }

  @override
  String healthTestAt(String duration) {
    return 'At $duration of runtime';
  }

  @override
  String healthTestAgo(String duration) {
    return '$duration ago';
  }

  @override
  String get healthTestRecent => 'Less than 1 hour ago';

  @override
  String healthRunTime(String days, String hours, String minutes) {
    return '${days}d ${hours}h ${minutes}m';
  }

  @override
  String get statusTitle => 'Status';

  @override
  String get statusSectionStorage => 'Storage';

  @override
  String get statusSectionAccount => 'Account';

  @override
  String get statusSectionServer => 'Server';

  @override
  String get statusDiskUsageUnavailable => 'Disk usage unavailable';

  @override
  String get statusDiskUsageUnavailableHint =>
      'The server did not report capacity for this source.';

  @override
  String statusUsedOfTotal(String used, String total, String percent) {
    return '$used of $total used ($percent%)';
  }

  @override
  String browserStorage(String used, String total, String free) {
    return '$used/$total used · $free free';
  }

  @override
  String statusFree(String free) {
    return '$free free';
  }

  @override
  String get statusUnknownUser => 'Unknown user';

  @override
  String get statusReadOnly => 'Read-only';

  @override
  String statusPermissions(String permissions) {
    return 'Permissions: $permissions';
  }

  @override
  String get statusPermCreate => 'create';

  @override
  String get statusPermModify => 'modify';

  @override
  String get statusLoadingServerInfo => 'Loading server info…';

  @override
  String get statusServerInfoUnavailable => 'Server info unavailable';

  @override
  String get statusRequiresAdmin => 'Requires an administrator account.';

  @override
  String get statusSignupEnabled => 'Signup enabled';

  @override
  String get statusSignupDisabled => 'Signup disabled';

  @override
  String get statusManageSharedLinks => 'Manage shared links';

  @override
  String textViewerCouldNotLoad(String name, String error) {
    return 'Could not load $name: $error';
  }

  @override
  String get textViewerEmptyFile => '(empty file)';

  @override
  String textViewerTooLarge(String size) {
    return 'Too large to preview ($size).';
  }

  @override
  String get transfersTitle => 'Transfers';

  @override
  String get transfersClearFinished => 'Clear finished';

  @override
  String get transfersEmpty => 'No transfers yet';

  @override
  String get transfersProgressSemantics => 'Transfer progress';

  @override
  String get transfersStatusQueued => 'Queued';

  @override
  String transfersStatusTransferring(int percent) {
    return 'Transferring $percent%';
  }

  @override
  String transfersStatusPaused(int percent) {
    return 'Paused $percent%';
  }

  @override
  String get transfersStatusRetrying => 'Waiting to retry…';

  @override
  String get transfersStatusComplete => 'Complete';

  @override
  String get transfersStatusFailed => 'Failed';

  @override
  String get transfersStatusCanceled => 'Canceled';

  @override
  String videoCouldNotPlay(String error) {
    return 'Could not play video:\n$error';
  }
}
