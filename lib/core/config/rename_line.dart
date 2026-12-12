/// Whether a saved purchase bill's lines can be renamed (DAS-223): the pencil
/// on each line and its sheet.
///
/// OFF until the backend's `PATCH /invoices/{id}/lines/{index}` is deployed:
/// against a server without it the pencil would only ever answer 404. Turn it
/// on for a test build with `--dart-define=RENAME_LINE=true`; tests set it
/// directly. The web app carries the same sheet.
bool kRenameLineEnabled = const bool.fromEnvironment('RENAME_LINE');
