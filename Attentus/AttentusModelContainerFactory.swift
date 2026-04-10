import SwiftData

enum AttentusModelContainerFactory {
    @MainActor
    static func make() throws -> ModelContainer {
        let schema = Schema(versionedSchema: AttentusSchemaV2.self)
        let modelConfiguration = ModelConfiguration(schema: schema)

        return try ModelContainer(
            for: schema,
            migrationPlan: AttentusMigrationPlan.self,
            configurations: [modelConfiguration]
        )
    }
}
