"""Generate an isolated simulator project from a checkout. Run from repository root."""
from pathlib import Path
import shutil
import tempfile
from uuid import uuid4

from fixtures import routes

templates = Path(__file__).parent
work = Path('.build/appstore')
work.mkdir(parents=True, exist_ok=True)
project = Path(tempfile.mkdtemp(dir=work, prefix='demo-'))
for folder in ['App', 'Sources', 'Localization', 'OpenBook.xcodeproj']:
    shutil.copytree(folder, project / folder, ignore=shutil.ignore_patterns('xcuserdata', '.DS_Store'))


def replace(file, old, new, expected=1):
    path = project / file
    source = path.read_text()
    if source.count(old) != expected:
        raise ValueError(f'Update screenshot setup for {file}')
    path.write_text(source.replace(old, new))


replace('OpenBook.xcodeproj/project.pbxproj', 'it.brancatelli.openbook.mobile;',
        'it.brancatelli.openbook.mobile.storeproofs;', 2)
replace('App/OpenBookApp.swift', '.tint(.indigo)',
        '.tint(.indigo).preferredColorScheme(CommandLine.arguments.contains("-night") ? .dark : .light)')
replace('App/NewPostView.swift', '.task { if !composer.uncertain { input.focus() } }', '')
replace('App/TimelineView.swift', '.task { await store.loadCurrentPerson() }',
        (templates / 'Scene.swift.txt').read_text())

store = 'App/AppStore.swift'
replace(store, 'let api = APIClient()', '''let api: APIClient = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PreviewTransport.self]
        return APIClient(session: URLSession(configuration: config))
    }()''')
replace(store, 'let follows = PersonFollows()', 'lazy var follows = PersonFollows(api: api)')
path = project / store
source = path.read_text()
start = source.index('        do {', source.index('deletion = AccountDeletion'))
end = source.index('\n    }', start)
# A fresh random placeholder satisfies the client model without a real login.
session = '''        let token = try! JSONDecoder().decode(TokenResponse.self, from: Data(#"{"access_token":"RANDOM_ID","token_type":"Bearer","expires_in":3600}"#.utf8))
        credentials = try! Credentials(instance: Instance("https://social.example"), clientID: "preview", token: token)
        account = ("01900000-0000-7000-8000-000000000003", URL(string:"http://127.0.0.1:46873/2.png"), "Mia Nord", "@mia@nord.example")'''
path.write_text(source[:start] + session.replace('RANDOM_ID', str(uuid4())) + source[end:] +
                '\n' + (templates / 'Transport.swift.txt').read_text() + '\n'.join(routes))
print(project.resolve())
