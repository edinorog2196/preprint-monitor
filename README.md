# Preprint Monitor

**A native macOS reader for following arXiv and deciding what to read next.** Choose the categories you follow, rank papers by your own interests, and keep reading lists on your Mac. Read PDFs in the app, save them for offline use, and copy BibTeX from the paper detail view.

Requires **macOS 14 or later**. The app ranks papers locally using your reading interests.

## Install and open

If a signed and notarized app ZIP is available under **Releases**, unzip it, move **Preprint Monitor.app** to **Applications**, and open it. You can also build the app from this checkout. Install the Xcode Command Line Tools or Xcode with Swift 6, then run:

```sh
Scripts/build-app.sh
open 'dist/Preprint Monitor.app'
```

## Set up your feed

1. Open **Settings → Feeds & Interests**. In **Category codes**, enter a comma-separated list such as `eess.IV, cs.CV, stat.ML`. Use the codes for your actual field. [arXiv category list](https://arxiv.org/category_taxonomy)
2. Click **+** under **Reading interests**. Give the interest a name and enter a few distinctive phrases in each field. Separate phrases with semicolons.
3. Click **Apply**, then open the **Ranked feed**. If needed, click **Refresh** or press **⌘R**.

Example interest:

| Field | Value to try |
| --- | --- |
| Interest name | Remote sensing |
| Strong phrases | `hyperspectral unmixing; spectral unmixing` |
| Related phrases | `remote sensing; multispectral imaging` |

Enable **This interest describes a method** for transferable techniques you want to follow across subjects. The app starts in Light mode with 115% text size and a magenta accent. Open **Settings → Appearance** to choose a theme, fonts, text size, and accent color.

### Research projects and citation checks

Both tools are optional. Citation review is most useful in fields indexed by INSPIRE.

- **Project overlap** — In **Settings → Research Projects**, click **+**, name your project, and describe the planned result in one sentence. Enter semicolon-separated phrases for the **System**, **Mechanism**, and **Deliverable**. For example, a project testing spectral unmixing under clouds might use `satellite imagery; multispectral imagery` for the system, `spectral unmixing; cloud masking` for the mechanism, and `fractional cover calibration; land cover uncertainty intervals` for the deliverable. Click **Apply** and review potential matches in **Scooping watch**.
- **Citation review** — In **Settings → General → Citation profile**, enter your INSPIRE author ID or profile URL and click **Apply**. Use **Sync** to refresh the publication list. Open a paper’s **Citation** tab to check INSPIRE references or extract the PDF bibliography. [INSPIRE](https://inspirehep.net/)

## Read and organize papers

- Use **Recent** to browse the latest several arXiv releases, **Latest** for the newest release, or choose a specific date. Use **All papers → Exclude revisions** to hide entries marked as revisions.
- Use **Search arXiv** to query by title, author, abstract, category, or arXiv ID. Use **Filter current view** to search within papers already loaded.
- Click the arXiv ID in the detail pane to open the paper online. Right-click it to **Copy arXiv Link**. **Copy BibTeX** is available below the abstract.
- Use **Add to List** to organize papers and **Save PDF** for offline reading. Set the destination in **Settings → General → Offline storage**.

## How ranking works

The app matches the phrases in each interest against the title and abstract. Strong matches earn more points and can surface papers as **Direct** or **Method**. Related matches can surface them as **Adjacent**. Matches in the title receive extra weight. The **Overview** tab shows which phrases matched. After at least three **Useful** and three **Off Topic** ratings, that feedback can modestly adjust future scores.

Citation and scooping assessments are screening signals for manual review. Read the paper and check the bibliography before acting on a citation suggestion. For project overlap, compare the paper’s result with your planned deliverable.

### Optional local summaries

Install and run Ollama with a local model. Get its exact tag with `ollama list`, paste the tag into **Settings → General → Optional local model**, and click **Apply**. **Analyze Abstract** in a paper’s **Overview** tab summarizes the selected title and abstract using Ollama on the same Mac. [Ollama CLI reference](https://docs.ollama.com/cli)

## Privacy

The app stores your library, reading feedback, interests, and research project notes under `~/Library/Application Support/Preprint Monitor`. Explicitly saved PDFs go to your chosen folder. The app makes requests to arXiv for listings, searches, and papers, and to INSPIRE for bibliography and optional author-profile lookups. Ranking and project screening run locally. **Analyze Abstract** sends the selected title and abstract to the local Ollama service.

## Development

```sh
Scripts/swiftpm.sh test --disable-xctest
node Tests/test-abstract.js
```

The abstract renderer test uses Node.js.

## License

Preprint Monitor is available under the [MIT License](LICENSE). Third-party notices for the bundled offline renderer are in [Resources/Abstract](Resources/Abstract).

Thank you to arXiv for use of its open access interoperability. This product was not reviewed or approved by, nor does it necessarily express or reflect the policies or opinions of, arXiv.

[arXiv API documentation](https://info.arxiv.org/help/api/user-manual.html) · [INSPIRE API documentation](https://github.com/inspirehep/rest-api-doc)
