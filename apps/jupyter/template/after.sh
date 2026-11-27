# Sourced by the job after JupyterLab has been started in the background.
# Wait for it to answer before the portal shows the "Connect" button.
echo "Waiting for JupyterLab to open port ${port}..."
if wait_until_port_used "${host}:${port}" 120; then
  echo "JupyterLab is listening on port ${port}."
else
  echo "Timed out waiting for JupyterLab to open port ${port}."
  pkill -P ${SCRIPT_PID}
  clean_up 1
fi
sleep 2
