import FlaccyCore
import MidgarCore
import UIKit

extension LyricsViewController: UITableViewDataSource {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        document.lines.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let line = document.lines[indexPath.row]
        let lit = litLines.contains(indexPath.row)
        if line.isInterlude {
            let cell = tableView.dequeueReusableCell(withIdentifier: InterludeCell.reuseID, for: indexPath) as! InterludeCell
            cell.configure(isCurrent: lit)
            if lit { cell.setLitBeats(line.litBeats(at: lastLyricTime)) }
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: LyricCell.reuseID, for: indexPath) as! LyricCell
        cell.configure(line: line, isCurrent: lit, size: textSize)
        if lit { cell.showProgress(line.progress(at: lastLyricTime)) }
        return cell
    }
}

extension LyricsViewController: UITableViewDelegate {

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let line = document.lines[indexPath.row]
        lineSelectionFeedback.impactOccurred()
        let target = line.start + (lyrics?.offsetSeconds ?? 0)
        AudioPlayer.shared.seek(to: max(0, target - Self.seekLeadIn))
        scrollResumeWorkItem?.cancel()
        isUserScrolling = false
        needsLineRefresh = true
        aimScroll(atRow: indexPath.row)
    }

    func tableView(
        _ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard MeaningPrompt.focus(document, index: indexPath.row) != nil else { return nil }
        let row = indexPath.row
        let shareable = isCurrentTrack
        let explainable = FlaccyModelRegion.modelsAvailable
        guard explainable || shareable else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIAction] = []
            if explainable {
                actions.append(UIAction(title: LyricsMeaningCopy.explainLine, image: UIImage(systemName: "text.book.closed")) { _ in
                    self?.presentMeaning(line: row)
                })
            }
            if shareable {
                actions.append(UIAction(title: LyricShareCopy.fromLine, image: UIImage(systemName: "quote.bubble")) { _ in
                    self?.presentLyricShare(line: row)
                })
            }
            return UIMenu(children: actions)
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollResumeWorkItem?.cancel()
        isUserScrolling = true
        cancelScroll()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        host?.pageDidScroll(scrollView)
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        host?.pageWillEndDragging(scrollView, target: &targetContentOffset.pointee)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        host?.pageDidEndDragging(scrollView)
        if !decelerate {
            scheduleScrollResume()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        scheduleScrollResume()
    }

    func scheduleScrollResume() {
        scrollResumeWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.returnToSong()
        }
        scrollResumeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + MidgarFilmPace.stretched(3), execute: workItem)
    }

    /// Glides back to the line being sung once the reader has stopped looking around.
    private func returnToSong() {
        isUserScrolling = false
        guard currentLineIndex >= 0, isShown else { return }
        aimScroll(atRow: currentLineIndex)
    }
}

/// A page of untimed words scrolls for itself and tells the player of it the way the timed lines do.
extension LyricsViewController: UITextViewDelegate {}
