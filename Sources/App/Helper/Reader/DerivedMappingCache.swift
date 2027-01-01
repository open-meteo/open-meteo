import Synchronization

/// Derived variable mappings shared between locations and requests.
///
/// Derivers are created for every location, but build the same mapping graph for each of them. Building it parses
/// variable names and allocates the graph for every variable, model and location. A deriver whose mappings do not
/// depend on the location keeps them in a table of this cache instead. A table holds the mappings of one reader type
/// and configuration, which must contain everything else the mappings depend on.
final class DerivedMappingCache<Configuration: Hashable & Sendable, Key: Hashable & Sendable>: Sendable {
    private struct TableKey: Hashable, Sendable {
        let reader: ObjectIdentifier
        let configuration: Configuration
    }

    private let tables = Mutex<[TableKey: DerivedMappingTable<Key>]>([:])

    /// Variables, including pressure and height levels, come from requests. Further mappings are built but not stored.
    let maximumMappingsPerTable: Int

    init(maximumMappingsPerTable: Int = 4096) {
        self.maximumMappingsPerTable = maximumMappingsPerTable
    }

    /// Table for derivers with the same reader type and configuration.
    func table<Reader>(reader: Reader.Type, configuration: Configuration) -> DerivedMappingTable<Key> {
        let key = TableKey(reader: ObjectIdentifier(Reader.self), configuration: configuration)
        return tables.withLock { tables in
            if let table = tables[key] {
                return table
            }
            let table = DerivedMappingTable<Key>(maximumMappings: maximumMappingsPerTable)
            tables[key] = table
            return table
        }
    }
}

/// Mappings of one reader type and configuration by variable, including variables without a mapping.
///
/// All mappings of a table have the same variable type, because tables are keyed by reader type.
final class DerivedMappingTable<Key: Hashable & Sendable>: Sendable {
    /// Mappings are immutable and capture no location, so they can be shared between tasks.
    private final class Entry<Variable>: @unchecked Sendable {
        let mapping: DerivedMapping<Variable>?

        init(mapping: DerivedMapping<Variable>?) {
            self.mapping = mapping
        }
    }

    private let mappings = Mutex<[Key: any AnyObject & Sendable]>([:])
    private let maximumMappings: Int

    init(maximumMappings: Int) {
        self.maximumMappings = maximumMappings
    }

    /// Return the stored mapping or build and store it. `build` runs without holding the lock.
    func mapping<Variable>(for key: Key, build: () -> DerivedMapping<Variable>?) -> DerivedMapping<Variable>? {
        if let entry = mappings.withLock({ $0[key] }) {
            return unsafeDowncast(entry, to: Entry<Variable>.self).mapping
        }
        let entry = Entry(mapping: build())
        mappings.withLock { mappings in
            if mappings.count < maximumMappings {
                mappings[key] = entry
            }
        }
        return entry.mapping
    }
}
