package system

import (
	"context"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

type Controller struct {
	sudoPath      string
	systemctlPath string
	rebootPath    string
	timeout       time.Duration
}

func NewController(sudoPath, systemctlPath, rebootPath string, timeout time.Duration) *Controller {
	return &Controller{
		sudoPath:      sudoPath,
		systemctlPath: systemctlPath,
		rebootPath:    rebootPath,
		timeout:       timeout,
	}
}

func (c *Controller) RestartMPD(ctx context.Context) error {
	return c.run(ctx, c.sudoPath, c.systemctlPath, "restart", "mpd")
}

func (c *Controller) Reboot(ctx context.Context) error {
	return c.run(ctx, c.sudoPath, c.rebootPath)
}

func (c *Controller) run(ctx context.Context, name string, args ...string) error {
	runCtx, cancel := context.WithTimeout(ctx, c.timeout)
	defer cancel()

	command := exec.CommandContext(runCtx, name, args...)
	output, err := command.CombinedOutput()
	if err != nil {
		return fmt.Errorf("%s %s: %w: %s", name, strings.Join(args, " "), err, strings.TrimSpace(string(output)))
	}
	return nil
}
