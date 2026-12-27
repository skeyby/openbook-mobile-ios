import SwiftUI
import Observation
import OpenBookCore

// Every context pushes the same value routes into the home's NavigationStack.
enum AppRoute: Hashable {
    case settings, deleteAccount, blockedAccounts, myProfile, followRequests, person(String), mention(PostMention), hashtag(PostHashtag), post(String), people(String, Relationship)
    case myCollections, collection(String), hashtags
    case notifications, messages, messageSearch, newMessage(MessageContact), conversation(UUID, focus: UUID? = nil)
    case postComment(postID: String, commentID: String)
}

@MainActor @Observable
final class AppNavigation {
    var path: [AppRoute] = []
    var block: BlockRequest?
    var report: ReportRequest?
    var quoteRequest: Post?
}
