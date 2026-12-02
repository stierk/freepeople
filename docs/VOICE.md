# Voice

How in-game text sounds. Applies to labels, tooltips, event messages, game-over text.

- **Language:** English. Terms from the CLAUDE.md glossary: *the Crown*, *Freisassen* / *Freisasse*,
  *Crown treasury*, *Commonhurst*, *subsidy*, *tariff*, *basic income*, *local tax*.
- **Hopeful, restrained.** A settlement under construction, not a doomed one. Plain, short, concrete.
- **Describe the system, not the person.** "Grain ran short at day 41" — never "X starved because
  they were lazy". Deaths read as a foresight failure of policy or timing, never bad luck, never
  deserved.
- **The Crown sets rules; it never commands.** Say "a subsidy of 2 on grain applies", not "you order
  farmers to...". No hire / fire / assign / recruit wording; no "villager", "peasant", "subject",
  "the player" (`tools/lint_vocab.py` enforces the obvious ones).
- **No cruelty for its own sake,** no gore, no jokes at an inhabitant's expense.
- **Numbers over adjectives** where the player must learn cause and effect (pillar 5).
