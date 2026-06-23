//
//  SyncTaskContainer.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import Foundation
import CoreData
import SwiftData
import Combine

/// A container class that manages the collection of domain `SyncTask` models and their corresponding presentation `SyncTaskViewModel` instances.
/// Provides a unified update function to persist domain changes into the database (SwiftData) and refresh view models.
final class SyncTaskContainer: ObservableObject {
    private let modelContext: ModelContext
    
    /// The collection of domain tasks.
    @Published var tasks: [SyncTask] = []
    /// The collection of view models corresponding to each domain task.
    @Published var viewModels: [SyncTaskViewModel] = []
    
    /// Initializes the container with a SwiftData `ModelContext` and fetches initial tasks.
    /// Also listens to context save notifications to keep tasks synchronized automatically.
    /// - Parameter modelContext: The context used for database operations.
    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        fetchTasks()
        
        // Listen to database save notifications to automatically refresh the container
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleContextDidSave),
            name: .NSManagedObjectContextDidSave,
            object: nil
        )
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc private func handleContextDidSave(_ notification: Notification) {
        fetchTasks()
    }
    
    /// Fetches all synchronization tasks from database, maps them to domain tasks and view models, and updates published arrays.
    func fetchTasks() {
        let descriptor = FetchDescriptor<SyncTaskDataModel>(sortBy: [SortDescriptor(\.name)])
        do {
            let dataModels = try modelContext.fetch(descriptor)
            let domainTasks = dataModels.map { $0.toSyncTask() }
            
            // Update on main thread to trigger UI updates safely
            DispatchQueue.main.async {
                self.tasks = domainTasks
                self.viewModels = domainTasks.map { SyncTaskViewModel(from: $0) }
            }
        } catch {
            print("Failed to fetch sync tasks: \(error)")
        }
    }
    
    /// Updates an existing synchronization task by its ID, persists the change to database, and refreshes the lists.
    /// - Parameter task: The updated domain `SyncTask` model.
    func update(_ task: SyncTask) {
        let taskId = task.id
        let descriptor = FetchDescriptor<SyncTaskDataModel>(
            predicate: #Predicate<SyncTaskDataModel> { $0.id == taskId }
        )
        
        do {
            if let dataModel = try modelContext.fetch(descriptor).first {
                dataModel.update(with: task)
                try modelContext.save()
            } else {
                print("Task with ID \(taskId) not found in the database.")
            }
        } catch {
            print("Failed to save updated task to database: \(error)")
        }
        
        // Note: No need to call fetchTasks() here because context saving
        // automatically triggers handleContextDidSave(_:) which refreshes the list.
    }
}
