/// Whether a saved sales bill can be edited (DAS-214).
///
/// OFF in every release until a GST practitioner confirms that editing a bill
/// after its month is acceptable (the Manager says when). Turn it on for a
/// test build with `--dart-define=SALE_EDIT=true`; tests set it directly.
bool kSaleEditEnabled = const bool.fromEnvironment('SALE_EDIT');
