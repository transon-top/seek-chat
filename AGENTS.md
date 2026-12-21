# SeekChat

Before handoff, run `./tool/ci/local_checks.sh`. `test/contracts/` enforces layering, logging/API-key sinks, UI imports, dependency pins, and generated files; fix failures instead of weakening those checks.

Keep secrets out of every new sink: API keys, request headers and bodies, prompts, and attachment bytes never belong in logs, plain preferences, databases, or archives. Review indirect flows; static checks cover only known sinks.

New UI uses `shadcn_ui`. Keep existing `material_ui` surfaces on `material_ui` unless the task is to migrate them.
