# Contract schemas

Each file here is the shape of one kind of contract. `tooling/validate/schema.py` enforces them, using only the keywords listed in its `KEYWORDS`. `ARCHITECTURE.md` says what each contract is for and where its files live.

To add a module: write `modules/<id>/README.md` and `modules/<id>/contract.json`, add the id to `config/catalog.json` and to the `modules` enum in `config/schema/product.schema.json`, then run `make verify`. Give every fact a source and a check date. Leave a list empty when you cannot source what would go in it.

To add a field to a contract: add it to the schema, write the failing test in `tests/generation/test_contracts.py`, then make `tooling/generate/resolve.py` carry it into the plan.
