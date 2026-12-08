"""Independent golden reference model for RTL_files/systolic_array.sv.

Models the specification-level behavior of an N x N weight-stationary signed
systolic array:
  - Active-low reset `rst_n` clears weights, output matrix, and FSM state.
  - `load_weights` is accepted only when `state == IDLE` (`busy == 0`), latching
    `weights` and asserting `ready` on the next clock edge.
  - `start` is accepted only when `ready == 1` (`state == IDLE && weight_loaded`),
    latching `A_in`, clearing `C_out`, and running `N * (2*N + 1)` cycles before
    pulsing `done = 1` for 1 cycle with `C_out = A_in * weights`.
"""

from typing import List


def _to_signed(val: int, bits: int) -> int:
    mask = (1 << bits) - 1
    val &= mask
    sign_bit = 1 << (bits - 1)
    return val - (1 << bits) if (val & sign_bit) else val


def _to_unsigned(val: int, bits: int) -> int:
    return val & ((1 << bits) - 1)


class GoldenModel:
    IDLE = 0
    RUNNING = 1

    def __init__(self, data_width: int = 8, n: int = 4):
        if n < 1:
            raise ValueError("N must be at least 1")
        self.data_width = data_width
        self.out_width = 4 * data_width
        self.n = n
        self.total_cycles = n * (2 * n + 1)
        self.reset()

    def reset(self) -> None:
        self.state = self.IDLE
        self.weight_loaded = 0
        self.weights = [[0] * self.n for _ in range(self.n)]
        self.a_mem = [[0] * self.n for _ in range(self.n)]
        self.c_out = [[0] * self.n for _ in range(self.n)]
        self.pending_c = [[0] * self.n for _ in range(self.n)]
        self.cycles_left = 0
        self.done = 0

    def _extract_matrix(self, inputs: dict, name: str) -> List[List[int]]:
        if name in inputs:
            mat = inputs[name]
            return [
                [_to_signed(int(mat[i][j]), self.data_width) for j in range(self.n)]
                for i in range(self.n)
            ]
        return [
            [
                _to_signed(int(inputs.get(f"{name}_{i}_{j}", 0)), self.data_width)
                for j in range(self.n)
            ]
            for i in range(self.n)
        ]

    def _outputs(self) -> dict:
        ready = 1 if (self.state == self.IDLE and self.weight_loaded == 1) else 0
        busy = 1 if self.state != self.IDLE else 0
        return {
            "ready": ready,
            "busy": busy,
            "done": self.done,
            "C_out": [row[:] for row in self.c_out],
        }

    def step(self, inputs: dict) -> dict:
        rst_n = int(inputs.get("rst_n", 1)) & 1
        if rst_n == 0:
            self.reset()
            return self._outputs()

        load_weights = int(inputs.get("load_weights", 0)) & 1
        start = int(inputs.get("start", 0)) & 1
        a_in = self._extract_matrix(inputs, "A_in")
        w_in = self._extract_matrix(inputs, "weights")

        self.done = 0

        if self.state == self.IDLE:
            ready_now = self.weight_loaded == 1
            if load_weights:
                self.weights = [row[:] for row in w_in]
                self.weight_loaded = 1

            if start and ready_now:
                self.a_mem = [row[:] for row in a_in]
                self.c_out = [[0] * self.n for _ in range(self.n)]
                # Precompute exact mathematical product using active weights
                for i in range(self.n):
                    for j in range(self.n):
                        acc = sum(self.a_mem[i][k] * self.weights[k][j] for k in range(self.n))
                        self.pending_c[i][j] = _to_unsigned(acc, self.out_width)
                self.state = self.RUNNING
                self.cycles_left = self.total_cycles
        else:
            # RUNNING: compute_cycle countdown
            self.cycles_left -= 1
            if self.cycles_left == 0:
                self.c_out = [row[:] for row in self.pending_c]
                self.state = self.IDLE
                self.done = 1

        return self._outputs()


if __name__ == "__main__":
    gm = GoldenModel(data_width=8, n=4)
    out = gm.step({"rst_n": 0})
    assert out["ready"] == 0 and out["busy"] == 0 and out["done"] == 0

    w = [[1, 2, 3, 4], [5, 6, 7, 8], [-1, -2, -3, -4], [0, 1, 0, -1]]
    a = [[2, 0, 1, -1], [1, 1, 1, 1], [-128, 0, 0, 0], [3, -2, 4, 1]]
    out = gm.step({"rst_n": 1, "load_weights": 1, "weights": w, "start": 0, "A_in": a})
    assert out["ready"] == 1 and out["busy"] == 0

    out = gm.step({"rst_n": 1, "load_weights": 0, "weights": w, "start": 1, "A_in": a})
    assert out["busy"] == 1 and out["ready"] == 0 and out["done"] == 0

    for _ in range(4 * (2 * 4 + 1)):
        out = gm.step({"rst_n": 1, "load_weights": 1, "start": 1})
    assert out["done"] == 1 and out["busy"] == 0 and out["ready"] == 1

    for i in range(4):
        for j in range(4):
            exp = sum(a[i][k] * w[k][j] for k in range(4))
            assert _to_signed(out["C_out"][i][j], 32) == exp
    print("systolic_array_golden.py self-check passed.")
