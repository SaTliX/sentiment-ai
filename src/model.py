import logging
import re

log = logging.getLogger(__name__)

# Deliberately simple keyword scorer (French vocabulary): the project is about
# the delivery pipeline, the model only gives it something to serve.
POSITIVE_WORDS = frozenset({"bien", "super", "excellent", "parfait", "bon", "aime", "adore"})
NEGATIVE_WORDS = frozenset({"mal", "nul", "horrible", "mauvais", "déteste", "pire"})
_WORD = re.compile(r"\w+")


class SentimentModel:
    def __init__(self):
        log.info("SentimentModel loaded")

    def predict(self, text: str) -> dict:
        # Whole words only: "bonjour" is not "bon", "normal" is not "mal".
        words = _WORD.findall(text.lower())
        pos = sum(1 for w in words if w in POSITIVE_WORDS)
        neg = sum(1 for w in words if w in NEGATIVE_WORDS)

        if pos > neg:
            return {"label": "POSITIVE", "score": _score(pos - neg), "text": text}
        if neg > pos:
            return {"label": "NEGATIVE", "score": _score(neg - pos), "text": text}
        return {"label": "NEUTRAL", "score": 0.5, "text": text}


def _score(margin: int) -> float:
    """Confidence grows with the keyword margin and is capped at 1.0."""
    return min(1.0, round(0.6 + 0.1 * margin, 2))
