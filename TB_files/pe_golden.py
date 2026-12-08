"""Independent golden reference model for RTL_files/pe.sv (DATA_WIDTH = 8)."""


def _to_signed(val: int, bits: int) -> int:
    mask = (1 << bits) - 1
    val &= mask
    sign_bit = 1 << (bits - 1)
    return val - (1 << bits) if (val & sign_bit) else val


def _to_unsigned(val: int, bits: int) -> int:
    return val & ((1 << bits) - 1)


class GoldenModel:
    def __init__(self, data_width: int = 8):
        self.data_width = data_width
        self.psum_width = 4 * data_width
        self.reset()

    def reset(self) -> None:
        self.weight_reg = 0
        self.activation_out = 0
        self.activation_valid_out = 0
        self.psum_out = 0
        self.psum_valid_out = 0

    def step(self, inputs: dict) -> dict:
        rst_n = int(inputs.get("rst_n", 1)) & 1
        if rst_n == 0:
            self.reset()
            return {
                "activation_valid_out": 0,
                "activation_out": 0,
                "psum_valid_out": 0,
                "psum_out": 0,
            }

        act_valid_in = int(inputs.get("activation_valid_in", 0)) & 1
        act_in = _to_signed(int(inputs.get("activation_in", 0)), self.data_width)
        load_weight = int(inputs.get("load_weight", 0)) & 1
        weight_in = _to_signed(int(inputs.get("weight_in", 0)), self.data_width)
        psum_valid_in = int(inputs.get("psum_valid_in", 0)) & 1
        psum_in = _to_signed(int(inputs.get("psum_in", 0)), self.psum_width)

        # Compute next state using pre-edge weight_reg
        next_act_valid = 1 if act_valid_in else 0
        next_act_out = _to_unsigned(act_in, self.data_width) if act_valid_in else self.activation_out

        if act_valid_in and psum_valid_in:
            next_psum_valid = 1
            mac_val = psum_in + (act_in * self.weight_reg)
            next_psum_out = _to_unsigned(mac_val, self.psum_width)
        else:
            next_psum_valid = 0
            next_psum_out = self.psum_out

        if load_weight:
            self.weight_reg = weight_in

        self.activation_valid_out = next_act_valid
        self.activation_out = next_act_out
        self.psum_valid_out = next_psum_valid
        self.psum_out = next_psum_out

        return {
            "activation_valid_out": self.activation_valid_out,
            "activation_out": self.activation_out,
            "psum_valid_out": self.psum_valid_out,
            "psum_out": self.psum_out,
        }
