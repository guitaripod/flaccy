use flaccy_library::server_sync::WaitingDevice;
use std::collections::HashSet;

/// The devices that ask to join and which of them the person has already answered. The server repeats its whole list whenever it
/// changes, and nobody is asked twice about the same question.
#[derive(Default)]
pub struct JoinQuestions {
    waiting: Vec<WaitingDevice>,
    answered: HashSet<String>,
}

impl JoinQuestions {
    /// Takes the server's list in place of the last one.
    pub fn take(&mut self, devices: Vec<WaitingDevice>) {
        self.answered.retain(|id| devices.iter().any(|device| device.id == *id));
        self.waiting = devices;
    }

    /// The person answered this question.
    pub fn settle(&mut self, id: &str) {
        self.answered.insert(id.to_owned());
    }

    /// The oldest question without an answer.
    pub fn next(&self) -> Option<&WaitingDevice> {
        self.waiting.iter().find(|device| !self.answered.contains(&device.id))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn device(id: &str) -> WaitingDevice {
        WaitingDevice { id: id.into(), name: format!("TV {id}"), code: "0412".into() }
    }

    #[test]
    fn each_question_is_asked_once_and_in_turn() {
        let mut questions = JoinQuestions::default();
        assert!(questions.next().is_none());
        questions.take(vec![device("a"), device("b")]);
        assert_eq!(questions.next(), Some(&device("a")));
        questions.settle("a");
        assert_eq!(questions.next(), Some(&device("b")));
        questions.take(vec![device("a"), device("b")]);
        assert_eq!(questions.next(), Some(&device("b")), "a repeated list asks nothing again");
        questions.take(vec![]);
        assert!(questions.next().is_none(), "a device that stopped waiting is not asked about");
    }

    #[test]
    fn answers_are_forgotten_with_the_questions_they_settled() {
        let mut questions = JoinQuestions::default();
        questions.take(vec![device("a")]);
        questions.settle("a");
        questions.take(vec![]);
        assert!(questions.answered.is_empty());
    }
}
