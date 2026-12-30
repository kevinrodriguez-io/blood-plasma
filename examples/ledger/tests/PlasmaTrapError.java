package blood.ledger;

public final class PlasmaTrapError extends IllegalStateException {
    public final int code;
    public final String trapMessage;

    public PlasmaTrapError(int code, String trapMessage) {
        super("Blood Plasma trap (code " + code + "): " + trapMessage);
        this.code = code;
        this.trapMessage = trapMessage;
    }
}
