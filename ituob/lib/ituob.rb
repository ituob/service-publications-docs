# frozen_string_literal: true

# ITU Operational Bulletin tools.
#
# Top-level entry point for the +ituob+ gem. Sets up framework adapters and
# autoloads the public API. Each submodule's file (e.g. +ituob/models.rb+)
# declares the leaf autoloads for its own namespace.
#
# Domain vocabulary is documented in +CONTEXT.md+ at the repository root.

require 'lutaml/model'

Lutaml::Model::Config.xml_adapter_type = :nokogiri
Lutaml::Model::Config.yaml_adapter_type = :standard_yaml
Lutaml::Model::Config.json_adapter_type = :standard_json

# Top-level namespace. Submodules are autoloaded on first reference.
module Ituob
  # Shared helpers used across model classes (text normalization, etc.).
  autoload :Helpers, 'ituob/helpers'

  # Where the register data tree lives (ITUOB_DATA_ROOT / checkout).
  autoload :DataRoot, 'ituob/data_root'

  # On-disk dataset directory abstraction (legacy validation API).
  autoload :Dataset, 'ituob/dataset'

  # Stateless utility modules (DeepFreeze, etc.).
  autoload :Support, 'ituob/support'

  # Canonical ITU Operational Bulletin date formatting (Roman-numeral month).
  autoload :ObDate, 'ituob/ob_date'

  # Per-dataset amendment/entry/action classes plus the OldIssue parser.
  autoload :Models, 'ituob/models'

  # Single-source-of-truth catalogs: publications, message types, action types.
  autoload :Catalogs, 'ituob/catalogs'

  # Domain value objects: IssueId, DatasetSlug, PublicationId, ChangeObject.
  autoload :Domain, 'ituob/domain'

  # Disk I/O abstractions: IssueRepository, DatasetRepository.
  autoload :Repositories, 'ituob/repositories'

  # Source content extractors: ProseMirrorExtractor, AdocTableExtractor.
  autoload :Extractors, 'ituob/extractors'

  # Idempotent cleanup passes following the Normalizer protocol.
  autoload :Normalizers, 'ituob/normalizers'

  # Invariant checks producing structured VerificationResults.
  autoload :Verifiers, 'ituob/verifiers'

  # Cleanup of decoded legacy document text.
  autoload :Legacy, 'ituob/legacy'

  # Rendered-output comparisons (deployed vs new HTML).
  autoload :Auditors, 'ituob/auditors'

  # Register / patch / replay model.
  autoload :Registers, 'ituob/registers'

  # Typed views of replayed register data.
  autoload :Projections, 'ituob/projections'
  autoload :Provider, 'ituob/projections/provider'

  # Readers for DOCX/DOC/PDF source documents.
  autoload :SourceDocuments, 'ituob/source_documents'
  autoload :Legacy, 'ituob/legacy'

  # Report generation (YAML/HTML summaries).
  autoload :Reporting, 'ituob/reporting'

  # Per-type renderers (OCP registry: add new renderers by registering).
  autoload :Renderers, 'ituob/renderers'

  # Parity tooling: URL mapping for cross-site audits.
  autoload :Parity, 'ituob/parity'

  # CLI subcommands (Thor-based): dataset, schema, …
  autoload :Commands, 'ituob/commands'

  # Top-level CLI entry point.
  autoload :Cli, 'ituob/cli'
end
