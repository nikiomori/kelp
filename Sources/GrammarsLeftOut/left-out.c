// The grammars CodeEditLanguages ships that Kelp never uses: the package has no highlight query for these languages,
// so their files and fenced blocks show as plain text either way. A grammar's object is linked from the package's
// container only when nothing else defines its function, so each one defined here keeps it out of the app: together
// they were 38 MB of each architecture's 163 MB. Each returns no grammar, as plain text does.
// Limit: if a later CodeEditLanguages adds a query for one of these, it stays plain text until its line goes.
#include "GrammarsLeftOut.h"

const void *tree_sitter_agda(void) { return 0; }
const void *tree_sitter_julia(void) { return 0; }
const void *tree_sitter_perl(void) { return 0; }
const void *tree_sitter_verilog(void) { return 0; }
