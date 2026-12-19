import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en')];

  /// Application title (task switcher / window title)
  ///
  /// In en, this message translates to:
  /// **'Ametsuyu Files'**
  String get appTitle;

  /// Generic dialog dismiss / abort button
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get actionCancel;

  /// Generic delete action (buttons, menus, tooltips)
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get actionDelete;

  /// Generic copy-to-clipboard action
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get actionCopy;

  /// Generic retry action after a failure
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get actionRetry;

  /// Generic rename action (sheet item, dialog title, confirm button)
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get actionRename;

  /// Generic download action
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get actionDownload;

  /// Generic create action (FAB tooltip, new-folder confirm)
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get actionCreate;

  /// Generic share action (system share-sheet)
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get actionShare;

  /// Move action in the selection bar
  ///
  /// In en, this message translates to:
  /// **'Move'**
  String get actionMove;

  /// Generic dialog close button
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get actionDone;

  /// Opens the file details sheet
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get actionDetails;

  /// Hand a file off to a native app
  ///
  /// In en, this message translates to:
  /// **'Open with…'**
  String get actionOpenWith;

  /// Pause a transfer
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get actionPause;

  /// Resume a paused transfer
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get actionResume;

  /// Lock the app (sign out, keep credentials)
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get actionLock;

  /// End a temporary sign-in
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get actionSignOut;

  /// Sign out and erase stored credentials
  ///
  /// In en, this message translates to:
  /// **'Sign out & forget'**
  String get actionSignOutForget;

  /// Skip this item in a conflict prompt
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get actionSkip;

  /// Keep both files in a conflict prompt (auto-renames)
  ///
  /// In en, this message translates to:
  /// **'Keep both'**
  String get actionKeepBoth;

  /// Overwrite the existing item in a conflict prompt
  ///
  /// In en, this message translates to:
  /// **'Overwrite'**
  String get actionOverwrite;

  /// Generic confirm button to proceed after a warning
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get actionContinue;

  /// Sign-in instructions
  ///
  /// In en, this message translates to:
  /// **'Sign in to your server.'**
  String get loginTitle;

  /// Accessibility label for the server type selector
  ///
  /// In en, this message translates to:
  /// **'Server type'**
  String get loginServerTypeLabel;

  /// FileBrowser Quantum option in the server type selector
  ///
  /// In en, this message translates to:
  /// **'Quantum'**
  String get loginServerTypeQuantum;

  /// OpenCloud option in the server type selector
  ///
  /// In en, this message translates to:
  /// **'OpenCloud'**
  String get loginServerTypeOpenCloud;

  /// Label of the server URL field
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get loginServerUrlLabel;

  /// Hint (example value) for the server URL field
  ///
  /// In en, this message translates to:
  /// **'https://files.example.com'**
  String get loginServerUrlHint;

  /// Label of the username field
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get loginUsernameLabel;

  /// Label of the password field
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get loginPasswordLabel;

  /// Open the OpenCloud sign-in page in the browser
  ///
  /// In en, this message translates to:
  /// **'Sign in with OpenCloud'**
  String get loginBrowser;

  /// How to sign in through the OpenCloud identity provider
  ///
  /// In en, this message translates to:
  /// **'Enter your username and password in your browser. If your server supports email sign-in, you can use your email address.'**
  String get loginBrowserHint;

  /// How to recover when browser sign-in fails
  ///
  /// In en, this message translates to:
  /// **'Couldn’t sign in with OpenCloud. Check the server address and app registration, or use an app token.'**
  String get loginBrowserError;

  /// Show the OpenCloud app token form
  ///
  /// In en, this message translates to:
  /// **'Use an app token'**
  String get loginUseAppToken;

  /// Return to OpenCloud browser sign-in
  ///
  /// In en, this message translates to:
  /// **'Use browser sign-in'**
  String get loginUseBrowser;

  /// Label of the OpenCloud app token field
  ///
  /// In en, this message translates to:
  /// **'App token'**
  String get loginAppTokenLabel;

  /// Where to create the app token for OpenCloud sign-in
  ///
  /// In en, this message translates to:
  /// **'In OpenCloud, open Manage account and select App Tokens.'**
  String get loginAppTokenHint;

  /// Validator message for an empty required field
  ///
  /// In en, this message translates to:
  /// **'Required'**
  String get loginValidationRequired;

  /// Validator message when the server URL is not https
  ///
  /// In en, this message translates to:
  /// **'Enter an HTTPS address without credentials, a query, or a fragment.'**
  String get loginValidationHttpsOnly;

  /// Save the account and sign in automatically
  ///
  /// In en, this message translates to:
  /// **'Remember me'**
  String get loginRemember;

  /// How the app handles a remembered account
  ///
  /// In en, this message translates to:
  /// **'Save my login and skip app unlock on this device.'**
  String get loginRememberHint;

  /// Enable automatic sign-in after unlocking
  ///
  /// In en, this message translates to:
  /// **'Stay signed in'**
  String get lockStaySignedIn;

  /// Effect of enabling automatic sign-in for a saved account
  ///
  /// In en, this message translates to:
  /// **'Skip app unlock next time I open Ametsuyu Files.'**
  String get lockStaySignedInHint;

  /// Login submit button
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get loginContinue;

  /// Tooltip to reveal the password
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get loginShowPassword;

  /// Tooltip to obscure the password
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get loginHidePassword;

  /// Tooltip to reveal the OpenCloud app token
  ///
  /// In en, this message translates to:
  /// **'Show app token'**
  String get loginShowAppToken;

  /// Tooltip to obscure the OpenCloud app token
  ///
  /// In en, this message translates to:
  /// **'Hide app token'**
  String get loginHideAppToken;

  /// Lock screen headline
  ///
  /// In en, this message translates to:
  /// **'Ametsuyu Files is locked'**
  String get lockTitle;

  /// Biometric unlock button
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get lockUnlock;

  /// Lock screen action to forget and set up another server
  ///
  /// In en, this message translates to:
  /// **'Forget current account'**
  String get lockUseDifferentServer;

  /// Drive picker title
  ///
  /// In en, this message translates to:
  /// **'Choose a drive'**
  String get sourceSelectTitle;

  /// OpenCloud space picker title
  ///
  /// In en, this message translates to:
  /// **'Choose a space'**
  String get sourceSelectSpaceTitle;

  /// Open the drive picker from Files
  ///
  /// In en, this message translates to:
  /// **'Switch drive'**
  String get switchDrive;

  /// No description provided for @addDrive.
  ///
  /// In en, this message translates to:
  /// **'Add drive'**
  String get addDrive;

  /// No description provided for @renameConnection.
  ///
  /// In en, this message translates to:
  /// **'Rename connection'**
  String get renameConnection;

  /// No description provided for @connectionName.
  ///
  /// In en, this message translates to:
  /// **'Connection name'**
  String get connectionName;

  /// No description provided for @duplicateConnection.
  ///
  /// In en, this message translates to:
  /// **'Choose a different connection name.'**
  String get duplicateConnection;

  /// No description provided for @connectionRenameFailed.
  ///
  /// In en, this message translates to:
  /// **'Can’t save the connection name. Try again.'**
  String get connectionRenameFailed;

  /// No description provided for @driveSignInFailed.
  ///
  /// In en, this message translates to:
  /// **'Can’t open this account. Check your server URL, sign-in details, and drive access.'**
  String get driveSignInFailed;

  /// No description provided for @driveChangeFailed.
  ///
  /// In en, this message translates to:
  /// **'Can’t switch accounts. Try again.'**
  String get driveChangeFailed;

  /// No description provided for @driveActiveTransfers.
  ///
  /// In en, this message translates to:
  /// **'Finish or cancel your transfers before you switch accounts.'**
  String get driveActiveTransfers;

  /// No description provided for @driveAlreadySaved.
  ///
  /// In en, this message translates to:
  /// **'You already saved this account. Choose it from Switch drive.'**
  String get driveAlreadySaved;

  /// No description provided for @driveUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This drive is no longer available. Use Add drive to check your access.'**
  String get driveUnavailable;

  /// No description provided for @driveRememberHint.
  ///
  /// In en, this message translates to:
  /// **'Reopen this account and drive when I start the app.'**
  String get driveRememberHint;

  /// Lock action labelled with the signed-in username
  ///
  /// In en, this message translates to:
  /// **'Lock ({username})'**
  String lockWithUser(String username);

  /// Label of the root breadcrumb (the source root)
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get breadcrumbsRoot;

  /// A file name contains a path or invalid characters
  ///
  /// In en, this message translates to:
  /// **'Enter a file or folder name without path separators or control characters.'**
  String get invalidFileName;

  /// The server returned unusable entries in a folder listing
  ///
  /// In en, this message translates to:
  /// **'Some items have invalid paths and can’t be shown.'**
  String get skippedPaths;

  /// Title of the root folder
  ///
  /// In en, this message translates to:
  /// **'My files'**
  String get myFiles;

  /// Open search for the current folder
  ///
  /// In en, this message translates to:
  /// **'Search files'**
  String get searchFiles;

  /// Show files as a list
  ///
  /// In en, this message translates to:
  /// **'List view'**
  String get listView;

  /// Show files as a grid
  ///
  /// In en, this message translates to:
  /// **'Grid view'**
  String get gridView;

  /// Shared links tab
  ///
  /// In en, this message translates to:
  /// **'Links'**
  String get linksTab;

  /// Open the actions for a single file or folder
  ///
  /// In en, this message translates to:
  /// **'Actions for {name}'**
  String itemActions(String name);

  /// Next step in a writable folder
  ///
  /// In en, this message translates to:
  /// **'Tap + to upload files or create a folder.'**
  String get emptyFolderHint;

  /// Tooltip: navigate to the parent directory
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get browserUpTooltip;

  /// Tooltip: open search
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get browserSearchTooltip;

  /// Tooltip: open the sort menu
  ///
  /// In en, this message translates to:
  /// **'Sort'**
  String get browserSortTooltip;

  /// Tooltip: reload the directory listing
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get browserRefreshTooltip;

  /// Tooltip: overflow menu
  ///
  /// In en, this message translates to:
  /// **'More options'**
  String get browserMoreOptionsTooltip;

  /// Sort menu: by name
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get sortName;

  /// Sort menu: by size
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get sortSize;

  /// Sort menu: by modification date
  ///
  /// In en, this message translates to:
  /// **'Date modified'**
  String get sortDateModified;

  /// Overflow menu: choose the default download folder
  ///
  /// In en, this message translates to:
  /// **'Download folder'**
  String get browserMenuDownloadFolder;

  /// Empty state of the directory grid
  ///
  /// In en, this message translates to:
  /// **'This folder is empty'**
  String get browserEmptyFolder;

  /// Selection app bar title: number of selected items
  ///
  /// In en, this message translates to:
  /// **'{count} selected'**
  String browserSelectedCount(int count);

  /// Tooltip: leave multiselect mode
  ///
  /// In en, this message translates to:
  /// **'Exit selection'**
  String get browserExitSelectionTooltip;

  /// Tooltip: select every visible item
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get browserSelectAll;

  /// Tooltip: clear the selection
  ///
  /// In en, this message translates to:
  /// **'Deselect all'**
  String get browserDeselectAll;

  /// Action sheet: download a folder as a zip archive
  ///
  /// In en, this message translates to:
  /// **'Download as zip'**
  String get browserDownloadAsZip;

  /// Create/show a public share link (sheet item and dialog title)
  ///
  /// In en, this message translates to:
  /// **'Share link'**
  String get browserShareLink;

  /// Title of the save-location dialog
  ///
  /// In en, this message translates to:
  /// **'Save download to'**
  String get browserSaveDownloadTo;

  /// Shown when no custom download folder is set
  ///
  /// In en, this message translates to:
  /// **'App storage (default)'**
  String get browserAppStorageDefault;

  /// Button that opens the directory picker
  ///
  /// In en, this message translates to:
  /// **'Change folder…'**
  String get browserChangeFolder;

  /// Snackbar after picking a default download folder
  ///
  /// In en, this message translates to:
  /// **'Downloads will save to {path}'**
  String browserDownloadsSaveTo(String path);

  /// Snackbar when a download is enqueued
  ///
  /// In en, this message translates to:
  /// **'Downloading {name}…'**
  String browserDownloadingItem(String name);

  /// Snackbar while fetching a file for open-with
  ///
  /// In en, this message translates to:
  /// **'Opening {name}…'**
  String browserOpeningItem(String name);

  /// Error: no native app handles the file type
  ///
  /// In en, this message translates to:
  /// **'No app installed can open {name}.'**
  String browserNoAppToOpen(String name);

  /// Error opening a file
  ///
  /// In en, this message translates to:
  /// **'Could not open {name}: {error}'**
  String browserCouldNotOpen(String name, String error);

  /// Label of the rename text field
  ///
  /// In en, this message translates to:
  /// **'New name'**
  String get browserNewNameLabel;

  /// Error snackbar when a rename fails
  ///
  /// In en, this message translates to:
  /// **'Rename failed: {error}'**
  String browserRenameFailed(String error);

  /// Delete confirmation dialog title for one item
  ///
  /// In en, this message translates to:
  /// **'Delete {name}?'**
  String browserDeleteItemTitle(String name);

  /// Delete confirmation body for a folder
  ///
  /// In en, this message translates to:
  /// **'This deletes the folder and everything in it.'**
  String get browserDeleteFolderWarning;

  /// Delete confirmation body for a file
  ///
  /// In en, this message translates to:
  /// **'This cannot be undone.'**
  String get browserDeleteFileWarning;

  /// Error snackbar when a delete fails
  ///
  /// In en, this message translates to:
  /// **'Delete failed: {error}'**
  String browserDeleteFailed(String error);

  /// Delete confirmation dialog title for a selection
  ///
  /// In en, this message translates to:
  /// **'Delete {count} item(s)?'**
  String browserDeleteCountTitle(int count);

  /// Delete confirmation body for a selection
  ///
  /// In en, this message translates to:
  /// **'Selected files and folders (with their contents) will be permanently deleted. This cannot be undone.'**
  String get browserDeleteSelectedWarning;

  /// Error snackbar listing per-item delete failures
  ///
  /// In en, this message translates to:
  /// **'Delete failed for {count} item(s):\n{failures}'**
  String browserDeleteFailedFor(int count, String failures);

  /// Snackbar when a multi-item zip download is enqueued
  ///
  /// In en, this message translates to:
  /// **'Downloading {count} item(s) as zip…'**
  String browserDownloadingCountZip(int count);

  /// Destination picker title for a move
  ///
  /// In en, this message translates to:
  /// **'Move to'**
  String get browserMoveTo;

  /// Destination picker title for a copy
  ///
  /// In en, this message translates to:
  /// **'Copy to'**
  String get browserCopyTo;

  /// Destination picker confirm for a move
  ///
  /// In en, this message translates to:
  /// **'Move here'**
  String get browserMoveHere;

  /// Destination picker confirm for a copy
  ///
  /// In en, this message translates to:
  /// **'Copy here'**
  String get browserCopyHere;

  /// Past-tense verb used in move batch summaries
  ///
  /// In en, this message translates to:
  /// **'Moved'**
  String get browserVerbMoved;

  /// Past-tense verb used in copy batch summaries
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get browserVerbCopied;

  /// Batch move/copy summary when some items failed
  ///
  /// In en, this message translates to:
  /// **'{verb} {succeeded}, skipped {skipped}; {failedCount} failed:\n{failures}'**
  String browserBatchFailedSummary(String verb, int succeeded, int skipped,
      int failedCount, String failures);

  /// Batch move/copy summary when the user aborted mid-batch
  ///
  /// In en, this message translates to:
  /// **'Cancelled; {verb} {succeeded}, skipped {skipped}'**
  String browserBatchCancelledSummary(String verb, int succeeded, int skipped);

  /// Batch move/copy success summary; skippedSuffix is empty or browserSkippedSuffix
  ///
  /// In en, this message translates to:
  /// **'{verb} {succeeded} item(s){skippedSuffix}'**
  String browserBatchDoneSummary(
      String verb, int succeeded, String skippedSuffix);

  /// Suffix appended to the batch success summary when items were skipped
  ///
  /// In en, this message translates to:
  /// **', skipped {count}'**
  String browserSkippedSuffix(int count);

  /// Name-conflict dialog title
  ///
  /// In en, this message translates to:
  /// **'Already exists'**
  String get conflictTitle;

  /// Name-conflict dialog body
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" already exists in the destination.'**
  String conflictBody(String name);

  /// Checkbox to reuse the conflict choice for the rest of the batch
  ///
  /// In en, this message translates to:
  /// **'Apply to all remaining'**
  String get conflictApplyToAll;

  /// Error when a download cannot start because the session is gone
  ///
  /// In en, this message translates to:
  /// **'Cannot download: session expired. Sign in again.'**
  String get errorSessionExpiredDownload;

  /// Error when open-with cannot start because the session is gone
  ///
  /// In en, this message translates to:
  /// **'Cannot open: session expired. Sign in again.'**
  String get errorSessionExpiredOpen;

  /// Error when an upload cannot start because the session is gone
  ///
  /// In en, this message translates to:
  /// **'Cannot upload: session expired. Sign in again.'**
  String get errorSessionExpiredUpload;

  /// Error snackbar when a transfer retry fails before it starts, e.g. the file to upload can no longer be read
  ///
  /// In en, this message translates to:
  /// **'Could not retry: {error}'**
  String transfersRetryFailed(String error);

  /// Error when a transfer retry cannot start because the session is gone
  ///
  /// In en, this message translates to:
  /// **'Cannot retry: session expired. Sign in again.'**
  String get errorSessionExpiredRetry;

  /// Error when sending file copies cannot start because the session is gone
  ///
  /// In en, this message translates to:
  /// **'Cannot share: session expired. Sign in again.'**
  String get errorSessionExpiredShare;

  /// Error snackbar when a folder upload fails
  ///
  /// In en, this message translates to:
  /// **'Folder upload failed: {error}'**
  String browserFolderUploadFailed(String error);

  /// Snackbar when a picked folder contains no files
  ///
  /// In en, this message translates to:
  /// **'No files found in \"{name}\"'**
  String browserNoFilesFoundIn(String name);

  /// Snackbar when a folder upload is enqueued
  ///
  /// In en, this message translates to:
  /// **'Uploading {count} file(s) from \"{name}\"…'**
  String browserUploadingCountFrom(int count, String name);

  /// Snackbar fragment after a folder upload: number of files in the picked folder that could not be read and were not uploaded
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file could not be read} other{{count} files could not be read}}'**
  String browserFolderUploadUnreadable(int count);

  /// Snackbar when file uploads are enqueued
  ///
  /// In en, this message translates to:
  /// **'Uploading {count} file(s)…'**
  String browserUploadingCount(int count);

  /// Snackbar fragment: number of uploads skipped due to conflicts
  ///
  /// In en, this message translates to:
  /// **'skipped {count}'**
  String browserSkippedCount(int count);

  /// Snackbar when every upload was skipped/cancelled
  ///
  /// In en, this message translates to:
  /// **'Nothing to upload'**
  String get browserNothingToUpload;

  /// Snackbar when an inbound share contains no file-backed items
  ///
  /// In en, this message translates to:
  /// **'Only files can be uploaded'**
  String get browserOnlyFilesUpload;

  /// Destination picker title for an inbound share upload
  ///
  /// In en, this message translates to:
  /// **'Upload {count} file(s) to'**
  String browserUploadCountTo(int count);

  /// Destination picker confirm for an inbound share upload
  ///
  /// In en, this message translates to:
  /// **'Upload here'**
  String get browserUploadHere;

  /// Create-folder action (menu item, dialog title, picker button)
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get browserNewFolder;

  /// Label of the new-folder name field
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get browserFolderNameLabel;

  /// Error snackbar when creating a folder fails
  ///
  /// In en, this message translates to:
  /// **'Could not create folder: {error}'**
  String browserCouldNotCreateFolder(String error);

  /// Create menu: upload files
  ///
  /// In en, this message translates to:
  /// **'Upload files'**
  String get browserUploadFiles;

  /// Create menu: upload files subtitle
  ///
  /// In en, this message translates to:
  /// **'Select one or more files'**
  String get browserUploadFilesSubtitle;

  /// Create menu: upload a folder
  ///
  /// In en, this message translates to:
  /// **'Upload folder'**
  String get browserUploadFolder;

  /// Create menu: upload folder subtitle
  ///
  /// In en, this message translates to:
  /// **'Uploads the folder and its contents'**
  String get browserUploadFolderSubtitle;

  /// Per-item batch error: illegal move destination
  ///
  /// In en, this message translates to:
  /// **'Can\'t move a folder into itself or a subfolder'**
  String get batchMoveIntoSelfError;

  /// Default destination picker title
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get destinationChooseFolder;

  /// Destination picker empty state (no files either)
  ///
  /// In en, this message translates to:
  /// **'No subfolders here'**
  String get destinationNoSubfolders;

  /// Destination picker empty state when only files exist
  ///
  /// In en, this message translates to:
  /// **'No subfolders ({count} file(s) hidden)'**
  String destinationNoSubfoldersHidden(int count);

  /// Confirmation snackbar after copying an error message
  ///
  /// In en, this message translates to:
  /// **'Error copied'**
  String get errorCopied;

  /// Snackbar action that copies the error text (uppercase)
  ///
  /// In en, this message translates to:
  /// **'COPY'**
  String get errorCopyAction;

  /// Shown when the modified timestamp is absent
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get fileDetailsUnknown;

  /// Confirmation snackbar after copying a detail value
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get fileDetailsCopied;

  /// Detail row label: server path
  ///
  /// In en, this message translates to:
  /// **'Path'**
  String get fileDetailsPath;

  /// Detail row label: file size
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get fileDetailsSize;

  /// Detail row label: modification time
  ///
  /// In en, this message translates to:
  /// **'Modified'**
  String get fileDetailsModified;

  /// Detail row label: file type
  ///
  /// In en, this message translates to:
  /// **'Type'**
  String get fileDetailsType;

  /// Detail row label: sha256 checksum
  ///
  /// In en, this message translates to:
  /// **'sha256'**
  String get fileDetailsSha256;

  /// Shown when the server returns an empty checksum
  ///
  /// In en, this message translates to:
  /// **'(empty)'**
  String get fileDetailsChecksumEmpty;

  /// Checksum button label while computing
  ///
  /// In en, this message translates to:
  /// **'Computing…'**
  String get fileDetailsComputing;

  /// Button that requests the sha256 checksum
  ///
  /// In en, this message translates to:
  /// **'Compute checksum (sha256)'**
  String get fileDetailsComputeChecksum;

  /// Error shown when the checksum request fails
  ///
  /// In en, this message translates to:
  /// **'Checksum failed: {error}'**
  String fileDetailsChecksumFailed(String error);

  /// Image viewer title: 1-based position, total count, file name
  ///
  /// In en, this message translates to:
  /// **'{position} / {total}  ·  {name}'**
  String galleryTitle(int position, int total, String name);

  /// Search field hint scoped to the current folder
  ///
  /// In en, this message translates to:
  /// **'Search in {name}…'**
  String searchHint(String name);

  /// Tooltip: clear the search query
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get searchClearTooltip;

  /// The app can filter the open folder but cannot search subfolders.
  ///
  /// In en, this message translates to:
  /// **'Server search unavailable. Showing matches in this folder only.'**
  String get searchFolderOnly;

  /// Search empty-query hint
  ///
  /// In en, this message translates to:
  /// **'Type to search this folder'**
  String get searchTypeToSearch;

  /// Hint when the query is below the server minimum length
  ///
  /// In en, this message translates to:
  /// **'Keep typing (at least {min} characters)'**
  String searchKeepTyping(int min);

  /// Search no-results state
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String searchNoResults(String query);

  /// Error snackbar when creating a share link fails
  ///
  /// In en, this message translates to:
  /// **'Could not create share: {error}'**
  String shareCouldNotCreate(String error);

  /// Share result: link requires a password
  ///
  /// In en, this message translates to:
  /// **'Password protected'**
  String get sharePasswordProtected;

  /// Share result: link has no password
  ///
  /// In en, this message translates to:
  /// **'No password'**
  String get shareNoPassword;

  /// Confirmation snackbar after copying a share URL
  ///
  /// In en, this message translates to:
  /// **'Link copied'**
  String get shareLinkCopied;

  /// Label of the optional share password field
  ///
  /// In en, this message translates to:
  /// **'Password (optional)'**
  String get shareDialogPasswordLabel;

  /// Label of the expiry amount field
  ///
  /// In en, this message translates to:
  /// **'Expires'**
  String get shareDialogExpiresLabel;

  /// OpenCloud rounds link expiry to the end of the selected UTC day.
  ///
  /// In en, this message translates to:
  /// **'Links expire at 23:59:59 UTC on the selected date.'**
  String get shareOpenCloudExpiry;

  /// Label of the expiry unit dropdown
  ///
  /// In en, this message translates to:
  /// **'Expiry'**
  String get shareDialogExpiryLabel;

  /// Validation error for the expiry amount
  ///
  /// In en, this message translates to:
  /// **'Enter a positive number'**
  String get shareDialogPositiveNumber;

  /// Confirm button of the create-share dialog
  ///
  /// In en, this message translates to:
  /// **'Create link'**
  String get shareDialogCreateLink;

  /// Share chooser option: send local copies via the system share sheet
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Send file} other{Send {count} files}}'**
  String shareSendCopy(num count);

  /// Subtitle of the send-copy share option when available
  ///
  /// In en, this message translates to:
  /// **'Share a copy through another app'**
  String get shareSendCopySubtitle;

  /// Subtitle of the send-copy share option when the selection contains a folder
  ///
  /// In en, this message translates to:
  /// **'Folders can\'t be sent as files'**
  String get shareSendFoldersUnsupported;

  /// Subtitle of the share-link option when available
  ///
  /// In en, this message translates to:
  /// **'Create a public link on the server'**
  String get shareLinkSubtitle;

  /// Subtitle of the share-link option when more than one item is selected
  ///
  /// In en, this message translates to:
  /// **'Select a single item to share a link'**
  String get shareLinkSelectOne;

  /// Snackbar while items download to the device before the system share sheet opens
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Preparing file…} other{Preparing {count} files…}}'**
  String sharePreparingCount(num count);

  /// Error snackbar when preparing/sending file copies fails
  ///
  /// In en, this message translates to:
  /// **'Could not send: {error}'**
  String shareCouldNotSend(String error);

  /// Confirmation title before downloading a large selection for sending
  ///
  /// In en, this message translates to:
  /// **'Send large files?'**
  String get shareLargeTitle;

  /// Confirmation body before downloading a large selection for sending
  ///
  /// In en, this message translates to:
  /// **'{size} will be downloaded to your device before sharing.'**
  String shareLargeBody(String size);

  /// Shares screen title and overflow menu item
  ///
  /// In en, this message translates to:
  /// **'Shared links'**
  String get sharesTitle;

  /// Delete-share confirmation dialog title
  ///
  /// In en, this message translates to:
  /// **'Delete share link?'**
  String get sharesDeleteTitle;

  /// Delete-share confirmation dialog body
  ///
  /// In en, this message translates to:
  /// **'The public link for \"{path}\" will stop working. This cannot be undone.'**
  String sharesDeleteBody(String path);

  /// Error snackbar when deleting a share fails
  ///
  /// In en, this message translates to:
  /// **'Could not delete share: {error}'**
  String sharesCouldNotDelete(String error);

  /// Shares screen empty state
  ///
  /// In en, this message translates to:
  /// **'No shared links yet'**
  String get sharesEmpty;

  /// Shares screen empty-state hint
  ///
  /// In en, this message translates to:
  /// **'Use “Share link” on a file or folder to create one.'**
  String get sharesEmptyHint;

  /// Tooltip of the per-share actions menu
  ///
  /// In en, this message translates to:
  /// **'Share actions'**
  String get sharesActionsTooltip;

  /// Share actions menu: copy the public URL
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get sharesCopyLink;

  /// No description provided for @healthTab.
  ///
  /// In en, this message translates to:
  /// **'Health'**
  String get healthTab;

  /// No description provided for @healthTitle.
  ///
  /// In en, this message translates to:
  /// **'NAS health'**
  String get healthTitle;

  /// No description provided for @healthEmpty.
  ///
  /// In en, this message translates to:
  /// **'Monitor your NAS'**
  String get healthEmpty;

  /// No description provided for @healthSetup.
  ///
  /// In en, this message translates to:
  /// **'Connect monitor'**
  String get healthSetup;

  /// No description provided for @healthSetupHint.
  ///
  /// In en, this message translates to:
  /// **'Check drives, CPU, and memory with a private NAS monitor. Ask your server administrator for its HTTPS address and read-only token. File browsing works without it.'**
  String get healthSetupHint;

  /// No description provided for @healthSettings.
  ///
  /// In en, this message translates to:
  /// **'Monitor settings'**
  String get healthSettings;

  /// No description provided for @healthAddress.
  ///
  /// In en, this message translates to:
  /// **'Monitor HTTPS address'**
  String get healthAddress;

  /// No description provided for @healthKey.
  ///
  /// In en, this message translates to:
  /// **'Read-only token'**
  String get healthKey;

  /// No description provided for @healthSecretHint.
  ///
  /// In en, this message translates to:
  /// **'Use a dedicated monitor token. Never enter an administrator password or a FileBrowser token.'**
  String get healthSecretHint;

  /// No description provided for @healthTemporary.
  ///
  /// In en, this message translates to:
  /// **'This connection lasts until you sign out.'**
  String get healthTemporary;

  /// No description provided for @healthSave.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get healthSave;

  /// No description provided for @healthDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get healthDisconnect;

  /// No description provided for @healthValidation.
  ///
  /// In en, this message translates to:
  /// **'Enter an HTTPS address and a valid read-only token with at least 32 characters.'**
  String get healthValidation;

  /// No description provided for @healthDenied.
  ///
  /// In en, this message translates to:
  /// **'The monitor rejected this token. Check your connection settings.'**
  String get healthDenied;

  /// No description provided for @healthUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Can’t reach the monitor. Check your private network and try again.'**
  String get healthUnavailable;

  /// No description provided for @healthInvalid.
  ///
  /// In en, this message translates to:
  /// **'The monitor returned an unsupported report.'**
  String get healthInvalid;

  /// No description provided for @healthStorage.
  ///
  /// In en, this message translates to:
  /// **'Can’t access your saved monitor settings.'**
  String get healthStorage;

  /// No description provided for @healthStale.
  ///
  /// In en, this message translates to:
  /// **'Out of date'**
  String get healthStale;

  /// No description provided for @healthUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get healthUnknown;

  /// No description provided for @healthPartial.
  ///
  /// In en, this message translates to:
  /// **'Some drive readings are unavailable.'**
  String get healthPartial;

  /// No description provided for @healthNoDrives.
  ///
  /// In en, this message translates to:
  /// **'No physical drive readings available.'**
  String get healthNoDrives;

  /// No description provided for @healthDrives.
  ///
  /// In en, this message translates to:
  /// **'Physical drives'**
  String get healthDrives;

  /// No description provided for @healthPools.
  ///
  /// In en, this message translates to:
  /// **'ZFS pools'**
  String get healthPools;

  /// No description provided for @poolOnline.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get poolOnline;

  /// No description provided for @poolDegraded.
  ///
  /// In en, this message translates to:
  /// **'Degraded'**
  String get poolDegraded;

  /// No description provided for @poolFaulted.
  ///
  /// In en, this message translates to:
  /// **'Faulted'**
  String get poolFaulted;

  /// No description provided for @poolRemoved.
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get poolRemoved;

  /// No description provided for @poolOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get poolOffline;

  /// No description provided for @poolSuspended.
  ///
  /// In en, this message translates to:
  /// **'Suspended'**
  String get poolSuspended;

  /// No description provided for @poolAvailable.
  ///
  /// In en, this message translates to:
  /// **'Available'**
  String get poolAvailable;

  /// No description provided for @poolInUse.
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get poolInUse;

  /// No description provided for @poolCheck.
  ///
  /// In en, this message translates to:
  /// **'Check pool'**
  String get poolCheck;

  /// No description provided for @poolState.
  ///
  /// In en, this message translates to:
  /// **'Pool state'**
  String get poolState;

  /// No description provided for @poolFree.
  ///
  /// In en, this message translates to:
  /// **'Free space'**
  String get poolFree;

  /// No description provided for @poolFragmentation.
  ///
  /// In en, this message translates to:
  /// **'Fragmentation'**
  String get poolFragmentation;

  /// No description provided for @poolErrors.
  ///
  /// In en, this message translates to:
  /// **'Pool errors'**
  String get poolErrors;

  /// No description provided for @poolDataErrors.
  ///
  /// In en, this message translates to:
  /// **'Data errors'**
  String get poolDataErrors;

  /// No description provided for @poolReadErrors.
  ///
  /// In en, this message translates to:
  /// **'Read errors'**
  String get poolReadErrors;

  /// No description provided for @poolWriteErrors.
  ///
  /// In en, this message translates to:
  /// **'Write errors'**
  String get poolWriteErrors;

  /// No description provided for @poolChecksumErrors.
  ///
  /// In en, this message translates to:
  /// **'Checksum errors'**
  String get poolChecksumErrors;

  /// No description provided for @poolScrub.
  ///
  /// In en, this message translates to:
  /// **'Scrub'**
  String get poolScrub;

  /// No description provided for @poolResilver.
  ///
  /// In en, this message translates to:
  /// **'Resilver'**
  String get poolResilver;

  /// No description provided for @poolLastScan.
  ///
  /// In en, this message translates to:
  /// **'Last scan'**
  String get poolLastScan;

  /// No description provided for @poolScanning.
  ///
  /// In en, this message translates to:
  /// **'In progress'**
  String get poolScanning;

  /// No description provided for @poolPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get poolPaused;

  /// No description provided for @poolFinished.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get poolFinished;

  /// No description provided for @poolCanceled.
  ///
  /// In en, this message translates to:
  /// **'Canceled'**
  String get poolCanceled;

  /// No description provided for @poolExamined.
  ///
  /// In en, this message translates to:
  /// **'Scanned'**
  String get poolExamined;

  /// No description provided for @poolRepaired.
  ///
  /// In en, this message translates to:
  /// **'Repaired'**
  String get poolRepaired;

  /// No description provided for @poolResilvered.
  ///
  /// In en, this message translates to:
  /// **'Resilvered'**
  String get poolResilvered;

  /// No description provided for @poolScanErrors.
  ///
  /// In en, this message translates to:
  /// **'Scan errors'**
  String get poolScanErrors;

  /// No description provided for @poolStarted.
  ///
  /// In en, this message translates to:
  /// **'Started'**
  String get poolStarted;

  /// No description provided for @poolEnded.
  ///
  /// In en, this message translates to:
  /// **'Ended'**
  String get poolEnded;

  /// No description provided for @poolMembers.
  ///
  /// In en, this message translates to:
  /// **'Pool devices'**
  String get poolMembers;

  /// No description provided for @poolMirror.
  ///
  /// In en, this message translates to:
  /// **'Mirror'**
  String get poolMirror;

  /// No description provided for @poolCache.
  ///
  /// In en, this message translates to:
  /// **'Cache'**
  String get poolCache;

  /// No description provided for @poolSpare.
  ///
  /// In en, this message translates to:
  /// **'Spare'**
  String get poolSpare;

  /// No description provided for @poolLog.
  ///
  /// In en, this message translates to:
  /// **'Log'**
  String get poolLog;

  /// No description provided for @poolSpecial.
  ///
  /// In en, this message translates to:
  /// **'Special'**
  String get poolSpecial;

  /// No description provided for @poolDedup.
  ///
  /// In en, this message translates to:
  /// **'Deduplication'**
  String get poolDedup;

  /// No description provided for @poolData.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get poolData;

  /// No description provided for @poolDeviceErrors.
  ///
  /// In en, this message translates to:
  /// **'Read {read} · Write {write} · Checksum {checksum}'**
  String poolDeviceErrors(String read, String write, String checksum);

  /// No description provided for @poolSlowIos.
  ///
  /// In en, this message translates to:
  /// **'Slow operations {count}'**
  String poolSlowIos(String count);

  /// No description provided for @healthAbout.
  ///
  /// In en, this message translates to:
  /// **'About this NAS'**
  String get healthAbout;

  /// No description provided for @healthCpu.
  ///
  /// In en, this message translates to:
  /// **'CPU'**
  String get healthCpu;

  /// No description provided for @healthRam.
  ///
  /// In en, this message translates to:
  /// **'RAM'**
  String get healthRam;

  /// No description provided for @healthOs.
  ///
  /// In en, this message translates to:
  /// **'Operating system'**
  String get healthOs;

  /// No description provided for @healthUptime.
  ///
  /// In en, this message translates to:
  /// **'Uptime'**
  String get healthUptime;

  /// No description provided for @healthHardware.
  ///
  /// In en, this message translates to:
  /// **'Hardware'**
  String get healthHardware;

  /// No description provided for @healthProcessor.
  ///
  /// In en, this message translates to:
  /// **'Processor'**
  String get healthProcessor;

  /// No description provided for @healthModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get healthModel;

  /// No description provided for @healthRole.
  ///
  /// In en, this message translates to:
  /// **'Role'**
  String get healthRole;

  /// No description provided for @healthCapacity.
  ///
  /// In en, this message translates to:
  /// **'Capacity'**
  String get healthCapacity;

  /// No description provided for @healthTemperature.
  ///
  /// In en, this message translates to:
  /// **'Temperature'**
  String get healthTemperature;

  /// No description provided for @healthTemp.
  ///
  /// In en, this message translates to:
  /// **'Temp'**
  String get healthTemp;

  /// No description provided for @healthSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get healthSystem;

  /// No description provided for @healthHottestDrive.
  ///
  /// In en, this message translates to:
  /// **'Hottest drive'**
  String get healthHottestDrive;

  /// No description provided for @healthNormal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get healthNormal;

  /// No description provided for @healthWarm.
  ///
  /// In en, this message translates to:
  /// **'Warm'**
  String get healthWarm;

  /// No description provided for @healthHot.
  ///
  /// In en, this message translates to:
  /// **'Hot'**
  String get healthHot;

  /// No description provided for @healthHours.
  ///
  /// In en, this message translates to:
  /// **'Power-on hours'**
  String get healthHours;

  /// No description provided for @healthHourCount.
  ///
  /// In en, this message translates to:
  /// **'{hours} h'**
  String healthHourCount(String hours);

  /// No description provided for @healthDayCount.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, =1{1 day} other{{days} days}}'**
  String healthDayCount(int days);

  /// No description provided for @healthDurationHours.
  ///
  /// In en, this message translates to:
  /// **'{hours, plural, =1{1 hour} other{{hours} hours}}'**
  String healthDurationHours(int hours);

  /// No description provided for @healthDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get healthDiagnostics;

  /// No description provided for @healthErrors.
  ///
  /// In en, this message translates to:
  /// **'Logged errors'**
  String get healthErrors;

  /// No description provided for @healthSelfTest.
  ///
  /// In en, this message translates to:
  /// **'Last self-test'**
  String get healthSelfTest;

  /// No description provided for @healthWear.
  ///
  /// In en, this message translates to:
  /// **'Endurance used'**
  String get healthWear;

  /// No description provided for @healthReallocated.
  ///
  /// In en, this message translates to:
  /// **'Reallocated sectors'**
  String get healthReallocated;

  /// No description provided for @healthPending.
  ///
  /// In en, this message translates to:
  /// **'Pending sectors'**
  String get healthPending;

  /// No description provided for @healthUncorrectable.
  ///
  /// In en, this message translates to:
  /// **'Offline uncorrectable'**
  String get healthUncorrectable;

  /// No description provided for @healthCrc.
  ///
  /// In en, this message translates to:
  /// **'CRC errors'**
  String get healthCrc;

  /// No description provided for @healthDefects.
  ///
  /// In en, this message translates to:
  /// **'Grown defects'**
  String get healthDefects;

  /// No description provided for @healthSmart.
  ///
  /// In en, this message translates to:
  /// **'SMART'**
  String get healthSmart;

  /// No description provided for @healthWarning.
  ///
  /// In en, this message translates to:
  /// **'Check drive'**
  String get healthWarning;

  /// No description provided for @healthFailed.
  ///
  /// In en, this message translates to:
  /// **'SMART failed'**
  String get healthFailed;

  /// No description provided for @healthPassed.
  ///
  /// In en, this message translates to:
  /// **'SMART passed'**
  String get healthPassed;

  /// No description provided for @healthNoSmart.
  ///
  /// In en, this message translates to:
  /// **'SMART unavailable'**
  String get healthNoSmart;

  /// No description provided for @healthUpdated.
  ///
  /// In en, this message translates to:
  /// **'Updated {time}'**
  String healthUpdated(String time);

  /// No description provided for @healthCores.
  ///
  /// In en, this message translates to:
  /// **'{used} of {total}\nlogical CPUs'**
  String healthCores(String used, String total);

  /// No description provided for @healthRamUsage.
  ///
  /// In en, this message translates to:
  /// **'{used} used\n{total} total'**
  String healthRamUsage(String used, String total);

  /// No description provided for @healthMemory.
  ///
  /// In en, this message translates to:
  /// **'{used} of {total}'**
  String healthMemory(String used, String total);

  /// No description provided for @healthTestAt.
  ///
  /// In en, this message translates to:
  /// **'At {duration} of runtime'**
  String healthTestAt(String duration);

  /// No description provided for @healthTestAgo.
  ///
  /// In en, this message translates to:
  /// **'{duration} ago'**
  String healthTestAgo(String duration);

  /// No description provided for @healthTestRecent.
  ///
  /// In en, this message translates to:
  /// **'Less than 1 hour ago'**
  String get healthTestRecent;

  /// No description provided for @healthRunTime.
  ///
  /// In en, this message translates to:
  /// **'{days}d {hours}h {minutes}m'**
  String healthRunTime(String days, String hours, String minutes);

  /// Status screen title and overflow menu item
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get statusTitle;

  /// Status section header: disk usage
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get statusSectionStorage;

  /// Status section header: signed-in user
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get statusSectionAccount;

  /// Status section header: server info
  ///
  /// In en, this message translates to:
  /// **'Server'**
  String get statusSectionServer;

  /// Shown when the source reports no capacity
  ///
  /// In en, this message translates to:
  /// **'Disk usage unavailable'**
  String get statusDiskUsageUnavailable;

  /// Subtitle explaining missing disk usage
  ///
  /// In en, this message translates to:
  /// **'The server did not report capacity for this source.'**
  String get statusDiskUsageUnavailableHint;

  /// Disk usage line; used/total are humanized sizes, percent has one decimal
  ///
  /// In en, this message translates to:
  /// **'{used} of {total} used ({percent}%)'**
  String statusUsedOfTotal(String used, String total, String percent);

  /// Space on the selected drive. Matching sizes share a unit.
  ///
  /// In en, this message translates to:
  /// **'{used}/{total} used · {free} free'**
  String browserStorage(String used, String total, String free);

  /// Free space line; free is a humanized size
  ///
  /// In en, this message translates to:
  /// **'{free} free'**
  String statusFree(String free);

  /// Shown when the username is unknown
  ///
  /// In en, this message translates to:
  /// **'Unknown user'**
  String get statusUnknownUser;

  /// Shown when the user has no write permissions
  ///
  /// In en, this message translates to:
  /// **'Read-only'**
  String get statusReadOnly;

  /// Comma-joined list of granted permissions
  ///
  /// In en, this message translates to:
  /// **'Permissions: {permissions}'**
  String statusPermissions(String permissions);

  /// Permission name: create
  ///
  /// In en, this message translates to:
  /// **'create'**
  String get statusPermCreate;

  /// Permission name: modify
  ///
  /// In en, this message translates to:
  /// **'modify'**
  String get statusPermModify;

  /// Server card while settings load
  ///
  /// In en, this message translates to:
  /// **'Loading server info…'**
  String get statusLoadingServerInfo;

  /// Server card when settings are inaccessible
  ///
  /// In en, this message translates to:
  /// **'Server info unavailable'**
  String get statusServerInfoUnavailable;

  /// Subtitle explaining missing server info
  ///
  /// In en, this message translates to:
  /// **'Requires an administrator account.'**
  String get statusRequiresAdmin;

  /// Server card subtitle when signup is on
  ///
  /// In en, this message translates to:
  /// **'Signup enabled'**
  String get statusSignupEnabled;

  /// Server card subtitle when signup is off
  ///
  /// In en, this message translates to:
  /// **'Signup disabled'**
  String get statusSignupDisabled;

  /// Button that opens the shares screen
  ///
  /// In en, this message translates to:
  /// **'Manage shared links'**
  String get statusManageSharedLinks;

  /// Error when fetching a text file fails
  ///
  /// In en, this message translates to:
  /// **'Could not load {name}: {error}'**
  String textViewerCouldNotLoad(String name, String error);

  /// Shown for a zero-byte text file
  ///
  /// In en, this message translates to:
  /// **'(empty file)'**
  String get textViewerEmptyFile;

  /// Shown when a text file exceeds the preview cap; size is humanized
  ///
  /// In en, this message translates to:
  /// **'Too large to preview ({size}).'**
  String textViewerTooLarge(String size);

  /// Transfers screen title and app bar tooltip
  ///
  /// In en, this message translates to:
  /// **'Transfers'**
  String get transfersTitle;

  /// Tooltip: remove completed/failed transfers from the list
  ///
  /// In en, this message translates to:
  /// **'Clear finished'**
  String get transfersClearFinished;

  /// Transfers screen empty state
  ///
  /// In en, this message translates to:
  /// **'No transfers yet'**
  String get transfersEmpty;

  /// Semantics label of the per-transfer progress bar
  ///
  /// In en, this message translates to:
  /// **'Transfer progress'**
  String get transfersProgressSemantics;

  /// Transfer status: waiting to start
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get transfersStatusQueued;

  /// Transfer status: running, with percent complete
  ///
  /// In en, this message translates to:
  /// **'Transferring {percent}%'**
  String transfersStatusTransferring(int percent);

  /// Transfer status: paused, with percent complete
  ///
  /// In en, this message translates to:
  /// **'Paused {percent}%'**
  String transfersStatusPaused(int percent);

  /// Transfer status: backing off before a retry
  ///
  /// In en, this message translates to:
  /// **'Waiting to retry…'**
  String get transfersStatusRetrying;

  /// Transfer status: finished successfully
  ///
  /// In en, this message translates to:
  /// **'Complete'**
  String get transfersStatusComplete;

  /// Transfer status: failed
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get transfersStatusFailed;

  /// Transfer status: canceled by the user
  ///
  /// In en, this message translates to:
  /// **'Canceled'**
  String get transfersStatusCanceled;

  /// Error shown (and copied) when video playback fails
  ///
  /// In en, this message translates to:
  /// **'Could not play video:\n{error}'**
  String videoCouldNotPlay(String error);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
