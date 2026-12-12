# SQLite ownership during photo import

## Observed failure

The system SQLite library on the test Mac reported threading mode 2. A database opened with `sqlite3_open` had a null `sqlite3_db_mutex`. During an EIP integration run on 7e06eb18, the main thread reached `DatabaseReader.fetchDictionary` via the imported asset notification while a utility thread was inside `DatabaseWriter.registerImportedImage`. Both stacks ended in the same SQLite library. The process exited with signal 11. The tests immediately preceding the crash had passed.

## Connection and transaction boundaries

The shared document connection is opened with read/write, create and FULLMUTEX flags. The separate read-only snapshot paths keep their own open modes. The per-connection mutex serializes SQLite calls. The importer also holds that recursive mutex for the full lifetime of one asset transaction. This keeps a second caller from observing partial variant or metadata rows between statements. The import must own its transaction. A caller that already has an open transaction cannot accidentally absorb an import or publish it before commit.

Opening, closing and creating documents share a recursive document lock with the transaction entry point. The importer captures the destination and document generation before dispatch. It checks the generation at the start of each file and again under the document lock before beginning SQL. Closing and reopening the same path changes the generation. SQL readers, metadata initialization and the writer inside the transaction use the same validated handle.

The lock order is document first, connection second. File copying and face analysis happen before the transaction. Smart Adjustments computes one set of deltas per original using the batch reference, then applies them to each variant in the configured stacking order. A custom destination containing only skipped duplicates can complete without an open database. The worker releases both before posting a committed asset on the main queue. A synchronous handoff lets observers finish reading that asset before the next registration. Both asset and completion notifications carry the document generation. The command center ignores an obsolete notification even when an earlier observer switched the document. A changed document stops the batch and suppresses completion actions such as opening a culling window. Already committed assets stay in the original document.

This boundary applies to the importer. Other code retaining a raw SQLite pointer across a document change needs its own lifetime protection.

## Verification

```sh
swift test --package-path src -c release --filter 'POImporterEIPIntegrationTests|PhotoshopImportTests|ImportTests|ImportLaunchConfigurationTests'
```

- The burst test reads the variant and job metadata of each of twelve assets at publication. Each notification must see a committed transaction with exactly the expected number of rows.
- The switch test replaces the document from the first asset observer. The second file must remain unimported. Reopen the original database and check the first asset survives.
- A concurrent reader attempts the connection mutex between two schema edits. It must see a busy mutex and resume with the complete schema after commit. An existing outer transaction must remain untouched.
- Reopening the same database must reject an earlier generation. A forced error after DDL must roll back the change and restore autocommit.
- On a disposable RAW copy, import a batch with job metadata into a temporary session with the application command center initialized. Verify the browser and the last selected variant, compare the copied bytes, then reopen the database to check UUIDs and metadata.
