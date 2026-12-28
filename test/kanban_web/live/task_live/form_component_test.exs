defmodule KanbanWeb.TaskLive.FormComponentTest do
  use KanbanWeb.ConnCase

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Schemas.Task.BehaviourTestRow
  alias Kanban.Tasks
  alias KanbanWeb.TaskLive.FormComponent

  describe "responsive layout (W1391)" do
    test "key files repeater row wraps so the Remove button drops on mobile" do
      user = user_fixture()
      board = board_fixture(user, %{field_visibility: %{"key_files" => true}})
      column = column_fixture(board)

      task =
        task_fixture(column, %{
          key_files: [%{file_path: "lib/kanban/tasks.ex", note: "core", position: 0}]
        })

      html =
        render_component(FormComponent,
          id: "edit-#{task.id}",
          title: "Edit Task",
          action: :edit_task,
          board: board,
          task: task,
          column_id: nil,
          current_scope: user_scope_fixture(user),
          patch: "/boards/#{board.id}"
        )

      # flex-wrap lets the Remove button drop to its own line at 375px so the
      # two file/note inputs are not squeezed into a non-wrapping row.
      assert html =~ "flex flex-wrap gap-2 items-start mb-2"
    end
  end

  describe "assignment history" do
    test "a row whose users are missing renders 'Unknown' instead of crashing" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      gone = user_fixture(%{name: "Gone Soon"})

      # Neither user (an old no-op intervention row), and a user since deleted
      # (the foreign keys nilify, so the id and the user are both nil).
      Kanban.Repo.insert!(%Kanban.Tasks.TaskHistory{task_id: task.id, type: :assignment})

      Kanban.Repo.insert!(%Kanban.Tasks.TaskHistory{
        task_id: task.id,
        type: :assignment,
        from_user_id: gone.id,
        to_user_id: user.id
      })

      Kanban.Repo.delete!(gone)

      html =
        render_component(FormComponent,
          id: "edit-#{task.id}",
          title: "Edit Task",
          action: :edit_task,
          board: board,
          task: Tasks.get_task_with_history!(task.id),
          column_id: nil,
          current_scope: user_scope_fixture(user),
          patch: "/boards/#{board.id}"
        )

      assert html =~ "Reassigned"
      assert html =~ "Unknown"
      assert html =~ "Assigned to"
      refute html =~ "Gone Soon"
    end
  end

  describe "update/2 for new task" do
    test "initializes form with default values" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      assert socket.assigns.task == task
      assert socket.assigns.action == :new_task
      assert socket.assigns.column_id == column.id
      assert socket.assigns.form
      assert is_list(socket.assigns.column_options)
    end

    test "builds column options for new task" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      _column2 = column_fixture(board, %{name: "In Progress"})
      _column3 = column_fixture(board, %{name: "Done"})
      task = %Tasks.Task{column_id: column1.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column1.id
          },
          %Phoenix.LiveView.Socket{}
        )

      assert length(socket.assigns.column_options) == 3
      option_labels = Enum.map(socket.assigns.column_options, fn {label, _id} -> label end)
      assert "To Do" in option_labels
      assert "In Progress" in option_labels
      assert "Done" in option_labels
    end

    test "excludes full columns from options for new task" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column2 = column_fixture(board, %{name: "In Progress", wip_limit: 1})
      _task1 = task_fixture(column2, %{title: "Existing task"})

      task = %Tasks.Task{column_id: column1.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column1.id
          },
          %Phoenix.LiveView.Socket{}
        )

      # Column2 should be excluded because it's at WIP limit
      option_ids = Enum.map(socket.assigns.column_options, fn {_label, id} -> id end)
      assert column1.id in option_ids
      refute column2.id in option_ids
    end

    test "includes current column even if at WIP limit for new task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do", wip_limit: 1})
      _existing_task = task_fixture(column, %{title: "Existing"})

      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      # Current column should be included even though it's at limit
      option_ids = Enum.map(socket.assigns.column_options, fn {_label, id} -> id end)
      assert column.id in option_ids
    end

    test "sets column_id in changeset when provided" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      assert socket.assigns.form.source.changes.column_id == column.id
    end
  end

  describe "update/2 for edit task" do
    test "loads task with history when editing" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Test Task"})

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      # Task should have task_histories preloaded
      assert socket.assigns.task.id == task.id
      assert Ecto.assoc_loaded?(socket.assigns.task.task_histories)
      # Should have one creation history
      refute Enum.empty?(socket.assigns.task.task_histories)
    end

    test "does not show column selector when editing task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Test Task"})

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      assert socket.assigns.action == :edit_task
      # Column options still built but not used in edit form
      assert is_list(socket.assigns.column_options)
    end

    test "builds column options excluding full columns for edit" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column2 = column_fixture(board, %{name: "In Progress", wip_limit: 1})
      _task1 = task_fixture(column2, %{title: "Blocking task"})
      task_to_edit = task_fixture(column1, %{title: "Task to edit"})

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task_to_edit,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      # Column2 should be excluded because it's at WIP limit and not the current column
      option_ids = Enum.map(socket.assigns.column_options, fn {_label, id} -> id end)
      assert column1.id in option_ids
      refute column2.id in option_ids
    end

    test "includes task's current column even if at WIP limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do", wip_limit: 2})
      task1 = task_fixture(column, %{title: "Task 1"})
      _task2 = task_fixture(column, %{title: "Task 2"})

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task1,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      # Current column should be included even though it's at limit
      option_ids = Enum.map(socket.assigns.column_options, fn {_label, id} -> id end)
      assert column.id in option_ids

      # Label should not show WIP limit warning for current column
      current_column_option =
        Enum.find(socket.assigns.column_options, fn {_label, id} -> id == column.id end)

      {label, _id} = current_column_option
      refute String.contains?(label, "WIP limit reached")
    end

    test "does not load history for new task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      # New task should not attempt to load history
      assert socket.assigns.task == task
    end
  end

  describe "handle_event validate" do
    test "updates changeset on validation" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "New Title"}},
          socket
        )

      assert updated_socket.assigns.form.source.changes.title == "New Title"
      assert updated_socket.assigns.form.source.action == :validate
    end

    test "shows validation errors" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => ""}},
          socket
        )

      assert updated_socket.assigns.form.source.action == :validate
      # Title error should be in changeset
      assert updated_socket.assigns.form.source.errors[:title]
    end
  end

  describe "column_options with WIP limits" do
    test "marks full columns with WIP limit warning" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column2 = column_fixture(board, %{name: "In Progress", wip_limit: 2})
      _task1 = task_fixture(column2, %{title: "Task 1"})
      _task2 = task_fixture(column2, %{title: "Task 2"})

      task = %Tasks.Task{column_id: column1.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column1.id
          },
          %Phoenix.LiveView.Socket{}
        )

      # Column2 should be excluded because it's at limit and not current column
      option_ids = Enum.map(socket.assigns.column_options, fn {_label, id} -> id end)
      refute column2.id in option_ids
    end

    test "includes all columns when none are at limit" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do", wip_limit: 5})
      column2 = column_fixture(board, %{name: "In Progress", wip_limit: 3})
      _task1 = task_fixture(column1, %{title: "Task 1"})

      task = %Tasks.Task{column_id: column1.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column1.id
          },
          %Phoenix.LiveView.Socket{}
        )

      # Both columns should be available
      option_ids = Enum.map(socket.assigns.column_options, fn {_label, id} -> id end)
      assert column1.id in option_ids
      assert column2.id in option_ids
    end

    test "handles columns with no WIP limit (0)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Done", wip_limit: 0})
      # Add many tasks - should not matter with no limit
      Enum.each(1..10, fn i ->
        task_fixture(column, %{title: "Task #{i}"})
      end)

      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      # Column should be available despite having many tasks
      option_ids = Enum.map(socket.assigns.column_options, fn {_label, id} -> id end)
      assert column.id in option_ids

      # Label should not show WIP limit warning
      column_option =
        Enum.find(socket.assigns.column_options, fn {_label, id} -> id == column.id end)

      {label, _id} = column_option
      refute String.contains?(label, "WIP limit reached")
    end
  end

  # Comment listing and posting moved to KanbanWeb.TaskLive.CommentThreadComponent
  # (W2210); its behaviour is covered in comment_thread_component_test.exs.
  describe "comment thread" do
    test "renders the shared comment thread when editing a saved task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Test Task"})
      {:ok, _} = user |> user_scope_fixture() |> Tasks.create_comment(task, %{"content" => "Hi"})

      html =
        render_component(FormComponent,
          id: "edit-#{task.id}",
          title: "Edit Task",
          action: :edit_task,
          board: board,
          task: task,
          column_id: nil,
          current_scope: user_scope_fixture(user),
          patch: "/boards/#{board.id}"
        )

      assert html =~ ~s(id="comment-thread-form-#{task.id}")
      assert html =~ "comment-thread-form-#{task.id}-composer"
      assert html =~ "Hi"
    end

    test "does not render a comment thread for a new task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      html =
        render_component(FormComponent,
          id: :new,
          title: "New Task",
          action: :new_task,
          board: board,
          task: %Tasks.Task{column_id: column.id},
          column_id: column.id,
          current_scope: user_scope_fixture(user),
          patch: "/boards/#{board.id}"
        )

      refute html =~ "data-comment-thread"
    end

    test "no longer owns comment state or the add_comment event" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Test Task"})

      {:ok, socket} =
        FormComponent.update(
          %{current_scope: %{user: user}, task: task, board: board, action: :edit_task},
          %Phoenix.LiveView.Socket{}
        )

      refute Map.has_key?(socket.assigns, :comment_form)
      assert Ecto.assoc_loaded?(socket.assigns.task.task_histories)
    end
  end

  describe "handle_event add-key-file" do
    test "adds new key file to empty list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-key-file", %{}, socket)

      key_files = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :key_files)
      assert length(key_files) == 1
      assert hd(key_files).position == 0
    end

    test "adds key file to existing list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          key_files: [
            %{file_path: "lib/tasks.ex", note: "First file", position: 0}
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-key-file", %{}, socket)

      key_files = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :key_files)
      assert length(key_files) == 2
      assert Enum.at(key_files, 1).position == 1
    end

    test "preserves existing key files when adding new one" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          key_files: [
            %{file_path: "lib/tasks.ex", note: "First file", position: 0}
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-key-file", %{}, socket)

      key_files = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :key_files)
      assert Enum.at(key_files, 0).file_path == "lib/tasks.ex"
      assert Enum.at(key_files, 0).note == "First file"
    end
  end

  describe "handle_event remove-key-file" do
    test "removes key file at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          key_files: [
            %{file_path: "lib/tasks.ex", note: "First", position: 0},
            %{file_path: "lib/tasks/task.ex", note: "Second", position: 1}
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-key-file", %{"index" => "0"}, socket)

      key_files = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :key_files)
      assert length(key_files) == 1
      assert hd(key_files).file_path == "lib/tasks/task.ex"
    end

    test "removes last key file" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          key_files: [
            %{file_path: "lib/tasks.ex", note: "Only file", position: 0}
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-key-file", %{"index" => "0"}, socket)

      key_files = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :key_files)
      assert Enum.empty?(key_files)
    end
  end

  describe "handle_event add-verification-step" do
    test "adds new verification step to empty list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-verification-step", %{}, socket)

      steps = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :verification_steps)
      assert length(steps) == 1
      assert hd(steps).position == 0
    end

    test "adds verification step to existing list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          verification_steps: [
            %{
              step_type: "command",
              step_text: "mix test",
              expected_result: "Success",
              position: 0
            }
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-verification-step", %{}, socket)

      steps = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :verification_steps)
      assert length(steps) == 2
      assert Enum.at(steps, 1).position == 1
    end
  end

  describe "handle_event remove-verification-step" do
    test "removes verification step at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          verification_steps: [
            %{
              step_type: "command",
              step_text: "mix test",
              expected_result: "Success",
              position: 0
            },
            %{
              step_type: "manual",
              step_text: "Check UI",
              expected_result: "Looks good",
              position: 1
            }
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-verification-step", %{"index" => "0"}, socket)

      steps = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :verification_steps)
      assert length(steps) == 1
      assert hd(steps).step_text == "Check UI"
    end
  end

  describe "handle_event add-technology" do
    test "adds empty technology to list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-technology", %{}, socket)

      tech_list =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :technology_requirements)

      assert length(tech_list) == 1
      assert hd(tech_list) == ""
    end

    test "adds technology to existing list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          technology_requirements: ["Phoenix", "Ecto"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-technology", %{}, socket)

      tech_list =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :technology_requirements)

      assert length(tech_list) == 3
      assert Enum.at(tech_list, 0) == "Phoenix"
      assert Enum.at(tech_list, 1) == "Ecto"
      assert Enum.at(tech_list, 2) == ""
    end
  end

  describe "handle_event remove-technology" do
    test "removes technology at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          technology_requirements: ["Phoenix", "Ecto", "LiveView"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-technology", %{"index" => "1"}, socket)

      tech_list =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :technology_requirements)

      assert length(tech_list) == 2
      assert tech_list == ["Phoenix", "LiveView"]
    end
  end

  describe "handle_event add-pitfall" do
    test "adds empty pitfall to list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-pitfall", %{}, socket)

      pitfalls = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :pitfalls)
      assert length(pitfalls) == 1
      assert hd(pitfalls) == ""
    end
  end

  describe "handle_event remove-pitfall" do
    test "removes pitfall at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          pitfalls: ["Don't forget to test", "Watch for race conditions"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-pitfall", %{"index" => "0"}, socket)

      pitfalls = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :pitfalls)
      assert length(pitfalls) == 1
      assert hd(pitfalls) == "Watch for race conditions"
    end
  end

  describe "handle_event add-out-of-scope" do
    test "adds empty out of scope item to list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-out-of-scope", %{}, socket)

      out_of_scope = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :out_of_scope)
      assert length(out_of_scope) == 1
      assert hd(out_of_scope) == ""
    end
  end

  describe "handle_event remove-out-of-scope" do
    test "removes out of scope item at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          out_of_scope: ["No UI changes", "No database migrations"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-out-of-scope", %{"index" => "1"}, socket)

      out_of_scope = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :out_of_scope)
      assert length(out_of_scope) == 1
      assert hd(out_of_scope) == "No UI changes"
    end
  end

  describe "handle_event add-dependency" do
    test "adds empty dependency to list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-dependency", %{}, socket)

      dependencies = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :dependencies)
      assert length(dependencies) == 1
      assert hd(dependencies) == ""
    end
  end

  describe "handle_event remove-dependency" do
    test "removes dependency at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      {:ok, dep1} = Tasks.create_task(column, %{"title" => "Dep A"})
      {:ok, dep2} = Tasks.create_task(column, %{"title" => "Dep B"})

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Test",
          "dependencies" => [dep1.identifier, dep2.identifier]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-dependency", %{"index" => "0"}, socket)

      dependencies = Ecto.Changeset.get_field(updated_socket.assigns.form.source, :dependencies)
      assert length(dependencies) == 1
      assert hd(dependencies) == dep2.identifier
    end
  end

  describe "handle_event add-capability" do
    test "adds empty capability to list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-capability", %{}, socket)

      capabilities =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :required_capabilities)

      assert length(capabilities) == 1
      assert hd(capabilities) == ""
    end
  end

  describe "handle_event add-capability-from-select" do
    test "adds capability from dropdown with non-empty value" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "add-capability-from-select",
          %{"new_capability" => "testing"},
          socket
        )

      capabilities =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :required_capabilities)

      assert capabilities == ["testing"]
    end

    test "prevents duplicate capabilities" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          required_capabilities: ["testing", "debugging"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "add-capability-from-select",
          %{"new_capability" => "testing"},
          socket
        )

      capabilities =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :required_capabilities)

      assert capabilities == ["testing", "debugging"]
      assert length(capabilities) == 2
    end

    test "adds capability to existing list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          required_capabilities: ["testing"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "add-capability-from-select",
          %{"new_capability" => "debugging"},
          socket
        )

      capabilities =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :required_capabilities)

      assert capabilities == ["testing", "debugging"]
    end

    test "ignores empty capability value" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "add-capability-from-select",
          %{"new_capability" => ""},
          socket
        )

      capabilities =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :required_capabilities)

      assert capabilities == [] || capabilities == nil
    end

    test "handles missing new_capability parameter" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-capability-from-select", %{}, socket)

      capabilities =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :required_capabilities)

      assert capabilities == [] || capabilities == nil
    end
  end

  describe "handle_event remove-capability" do
    test "removes capability at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          required_capabilities: ["testing", "debugging", "code_generation"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-capability", %{"index" => "1"}, socket)

      capabilities =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :required_capabilities)

      assert length(capabilities) == 2
      assert capabilities == ["testing", "code_generation"]
    end

    test "saving task with all capabilities removed updates to empty array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test Task",
          required_capabilities: ["testing", "debugging"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, _updated_socket} =
        FormComponent.handle_event(
          "save",
          %{
            "task" => %{
              "title" => "Test Task",
              "required_capabilities" => [""]
            }
          },
          socket
        )

      updated_task = Tasks.get_task!(task.id)
      assert updated_task.required_capabilities == []
    end
  end

  describe "handle_event save for new task" do
    test "creates task with all rich fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      prerequisite = task_fixture(column, %{title: "Prerequisite"})
      socket = new_task_socket(user, board, column)

      task_params = %{
        "title" => "Rich Task",
        "description" => "Full task with all fields",
        "complexity" => "medium",
        "why" => "To test all fields",
        "what" => "Create comprehensive test",
        "where_context" => "test/",
        "technology_requirements" => ["Phoenix", "LiveView"],
        "pitfalls" => ["Don't forget validation"],
        "out_of_scope" => ["No UI styling"],
        "dependencies" => [prerequisite.identifier]
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      # Verify task was created
      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Rich Task")
      assert created_task
      assert created_task.complexity == :medium
      assert created_task.why == "To test all fields"
      assert created_task.technology_requirements == ["Phoenix", "LiveView"]
      assert created_task.dependencies == [prerequisite.identifier]
    end

    test "refuses a dependency that names no task on the board and creates nothing" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      socket = new_task_socket(user, board, column)

      task_params = %{"title" => "Dangling dependency", "dependencies" => ["W900"]}

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      refute Kanban.Repo.get_by(Tasks.Task, title: "Dangling dependency")

      assert {"lists tasks that are not on this board: %{identifiers}", _} =
               updated_socket.assigns.form.source.errors[:dependencies]
    end
  end

  defp new_task_socket(user, board, column) do
    {:ok, socket} =
      FormComponent.update(
        %{
          current_scope: %{user: user},
          task: %Tasks.Task{column_id: column.id},
          board: board,
          action: :new_task,
          column_id: column.id,
          patch: "/boards/#{board.id}"
        },
        %Phoenix.LiveView.Socket{}
      )

    # Initialize flash so the save path can put one
    Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
  end

  describe "handle_event save for edit task" do
    test "updates task with rich fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Original Title",
          complexity: :small
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      # Initialize flash
      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Updated Title",
        "complexity" => "large",
        "technology_requirements" => ["Ecto"]
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      # Verify task was updated
      updated_task = Kanban.Repo.get!(Tasks.Task, task.id)
      assert updated_task.title == "Updated Title"
      assert updated_task.complexity == :large
      assert updated_task.technology_requirements == ["Ecto"]
    end
  end

  describe "handle_event save cannot nest a goal (D354)" do
    test "saving a goal with a parent goal shows the type error and changes nothing" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      parent = task_fixture(column, %{title: "D354 form parent", type: :goal})
      goal = task_fixture(column, %{title: "D354 form goal", type: :goal})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: goal,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{"title" => "D354 form goal", "parent_id" => to_string(parent.id)}

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get!(Tasks.Task, goal.id).parent_id == nil

      assert {Kanban.Tasks.Task.HierarchyValidations.nested_goal_message(), []} ==
               updated_socket.assigns.form.source.errors[:type]
    end
  end

  describe "handle_event save refuses a credential-shaped security consideration (W2382)" do
    # Fake value only.
    @form_token "ghp_abcdefghij0123456789"

    defp w2382_form_socket(user, board, task, action, extra \\ %{}) do
      assigns =
        Map.merge(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: action,
            patch: "/boards/#{board.id}"
          },
          extra
        )

      {:ok, socket} = FormComponent.update(assigns, %Phoenix.LiveView.Socket{})

      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end

    test "a new task shows the position-only error on the field and is not created" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      socket =
        w2382_form_socket(user, board, %Tasks.Task{column_id: column.id}, :new_task, %{
          column_id: column.id
        })

      task_params = %{
        "title" => "W2382 form task",
        # The blank row is dropped before positions are counted.
        "security_considerations" => ["", "uses #{@form_token}"]
      }

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      refute Kanban.Repo.get_by(Tasks.Task, title: "W2382 form task")

      assert {Kanban.Tasks.Task.MapFieldValidations.credential_entry_message(), [position: 1]} ==
               updated_socket.assigns.form.source.errors[:security_considerations]

      refute inspect(updated_socket.assigns.form.source.errors) =~ @form_token
    end

    test "an existing task with a stored credential-shaped consideration still saves other edits" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "W2382 legacy form"})

      task =
        task
        |> Ecto.Changeset.change(security_considerations: [@form_token])
        |> Kanban.Repo.update!()

      socket = w2382_form_socket(user, board, task, :edit_task)

      task_params = %{
        "title" => "W2382 legacy form renamed",
        "security_considerations" => [@form_token]
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get!(Tasks.Task, task.id).title == "W2382 legacy form renamed"
    end
  end

  describe "handle_event save keeps the identifier server-owned (D354)" do
    test "a crafted edit save cannot copy another task's identifier" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      other = task_fixture(column, %{title: "D354 other"})
      task = task_fixture(column, %{title: "D354 edited"})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{"title" => "D354 edited again", "identifier" => other.identifier}

      {:noreply, _socket} = FormComponent.handle_event("save", %{"task" => task_params}, socket)

      reloaded = Kanban.Repo.get!(Tasks.Task, task.id)
      assert reloaded.title == "D354 edited again"
      assert reloaded.identifier == task.identifier
      refute reloaded.identifier == other.identifier
    end
  end

  describe "clearing the last value of a list or a section (D592)" do
    setup :register_and_log_in_user

    for {field, event, row} <- [
          {:key_files, "remove-key-file", %{file_path: "lib/a.ex", position: 0}},
          {:verification_steps, "remove-verification-step",
           %{step_type: "command", step_text: "mix test", position: 0}}
        ] do
      test "removing the last row of #{field} is saved", %{conn: conn, user: user} do
        task = editable_task(user, %{unquote(field) => [unquote(Macro.escape(row))]})
        assert [_row] = task |> Kanban.Repo.reload!() |> Map.fetch!(unquote(field))

        view = open_edit(conn, task)
        view |> element(~s(#task-form button[phx-click="#{unquote(event)}"])) |> render_click()
        view |> form("#task-form") |> render_submit()

        assert task |> Kanban.Repo.reload!() |> Map.fetch!(unquote(field)) == []
      end
    end

    test "removing every behaviour test row is saved", %{conn: conn, user: user} do
      rows =
        for {category, position} <- Enum.with_index(BehaviourTestRow.categories()) do
          %{
            category: category,
            behaviour: "Works",
            test_name: "works",
            type: "unit",
            status: "planned",
            position: position
          }
        end

      task = editable_task(user, %{behaviour_test_matrix: rows})
      assert length(Kanban.Repo.reload!(task).behaviour_test_matrix) == length(rows)
      view = open_edit(conn, task)
      remove = ~s(#task-form button[phx-click="remove-behaviour-test-row"][phx-value-index="0"])
      for _row <- rows, do: view |> element(remove) |> render_click()
      view |> form("#task-form") |> render_submit()

      assert Kanban.Repo.reload!(task).behaviour_test_matrix == []
    end

    test "a row added after the last one was removed is saved alone", %{conn: conn, user: user} do
      task = editable_task(user, %{key_files: [%{file_path: "lib/a.ex", position: 0}]})
      view = open_edit(conn, task)
      view |> element(~s(#task-form button[phx-click="remove-key-file"])) |> render_click()
      view |> element(~s(#task-form button[phx-click="add-key-file"])) |> render_click()
      refute has_element?(view, "#task-form [name='task[key_files][]']")

      view
      |> form("#task-form", task: %{key_files: %{"0" => %{file_path: "lib/b.ex"}}})
      |> render_submit()

      assert [%{file_path: "lib/b.ex"}] = Kanban.Repo.reload!(task).key_files
    end

    test "clearing the only agent name keeps its section open and is saved with its other edits",
         %{conn: conn, user: user} do
      task = editable_task(user, %{created_by_agent: "Claude"})
      view = open_edit(conn, task)
      typed = %{created_by_agent: "", completion_summary: "Written after clearing"}
      view |> form("#task-form", task: %{created_by_agent: ""}) |> render_change()
      assert has_element?(view, "#task-form [name='task[created_by_agent]']")
      view |> form("#task-form", task: typed) |> render_submit()

      assert %{created_by_agent: nil, completion_summary: "Written after clearing"} =
               Kanban.Repo.reload!(task)
    end

    test "clearing the only actual metric keeps its section open and is saved with its other edits",
         %{conn: conn, user: user} do
      task = editable_task(user, %{time_spent_minutes: 30})
      view = open_edit(conn, task)
      view |> form("#task-form", task: %{time_spent_minutes: ""}) |> render_change()
      assert has_element?(view, "#task-form [name='task[time_spent_minutes]']")

      view
      |> form("#task-form", task: %{time_spent_minutes: "", actual_files_changed: "lib/a.ex"})
      |> render_submit()

      assert %{time_spent_minutes: nil, actual_files_changed: "lib/a.ex"} =
               Kanban.Repo.reload!(task)
    end

    defp editable_task(user, attrs) do
      visible = Map.new(~w[key_files verification_steps behaviour_test_matrix], &{&1, true})

      {:ok, board} =
        user
        |> ai_optimized_board_fixture()
        |> Kanban.Boards.update_field_visibility(visible, user)

      column = board |> Kanban.Columns.list_columns() |> hd()
      column |> task_fixture(attrs) |> Kanban.Repo.preload(column: :board)
    end

    defp open_edit(conn, task) do
      {:ok, view, _html} = live(conn, ~p"/boards/#{task.column.board}/tasks/#{task}/edit")
      view
    end
  end

  describe "a save event with forged fields (D592)" do
    setup :register_and_log_in_user

    test "form component: pushing a save event with forged owner and target fields leaves them unchanged",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      goal = task_fixture(column_fixture(board), %{title: "Mine", type: :goal})
      stranger = user_fixture()
      target = Kanban.TargetsFixtures.delivery_target_fixture(stranger)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/tasks/#{goal}/edit")

      view
      |> element("#task-form")
      |> render_submit(%{
        "task" => %{
          "title" => "Still mine",
          "created_by_id" => stranger.id,
          "completed_by_id" => stranger.id,
          "target_id" => target.id
        }
      })

      saved = Kanban.Repo.reload!(goal)
      assert saved.title == "Still mine"

      assert {saved.created_by_id, saved.completed_by_id, saved.target_id} ==
               {goal.created_by_id, nil, nil}
    end

    test "changing one field of a new task shows no error on the title nobody has used yet",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")
      form = element(view, "#task-form")

      unused = %{"title" => "", "_unused_title" => "", "description" => "Typed"}
      refute render_change(form, %{"task" => unused}) =~ "can&#39;t be blank"

      assert render_change(form, %{"task" => Map.delete(unused, "_unused_title")}) =~
               "can&#39;t be blank"
    end
  end

  describe "handle_event save for edit task keeps unedited map keys" do
    test "a save keeps testing_strategy keys the form has no inputs for" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          testing_strategy: %{
            "unit_tests" => ["Unit"],
            "edge_cases" => ["Board with zero completed tasks"],
            "coverage_target" => "All new metric query functions covered"
          }
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Renamed",
        "testing_strategy" => %{
          "unit_tests" => ["", "Unit"],
          "integration_tests" => [""],
          "manual_tests" => [""]
        }
      }

      {:noreply, _socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      saved = Kanban.Repo.get!(Tasks.Task, task.id)
      assert saved.title == "Renamed"
      assert saved.testing_strategy["unit_tests"] == ["Unit"]
      assert saved.testing_strategy["edge_cases"] == ["Board with zero completed tasks"]

      assert saved.testing_strategy["coverage_target"] ==
               "All new metric query functions covered"
    end
  end

  describe "security: cross-board task creation prevention" do
    test "prevents creating task in another user's board column" do
      # Setup: Create two users with their own boards
      user1 = user_fixture(%{email: "user1@example.com"})
      user2 = user_fixture(%{email: "user2@example.com"})

      board1 = board_fixture(user1)
      board2 = board_fixture(user2)

      column1 = column_fixture(board1, %{name: "Board 1 Column"})
      column2 = column_fixture(board2, %{name: "Board 2 Column"})

      task = %Tasks.Task{column_id: column1.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user1},
            task: task,
            board: board1,
            action: :new_task,
            column_id: column1.id,
            patch: "/boards/#{board1.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      # Attempt: Try to create task with column_id from board2
      task_params = %{
        "title" => "Malicious Task",
        "column_id" => column2.id
      }

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      # Verify: Task was NOT created
      assert Kanban.Repo.get_by(Tasks.Task, title: "Malicious Task") == nil

      # Verify: Error message is shown
      assert updated_socket.assigns.error_message == "Security error: Invalid column"

      # Verify: Form has error
      assert updated_socket.assigns.form.source.errors[:column_id] != nil
    end

    test "prevents moving task to another user's board column via edit" do
      # Setup: Create two users with their own boards
      user1 = user_fixture(%{email: "user1@example.com"})
      user2 = user_fixture(%{email: "user2@example.com"})

      board1 = board_fixture(user1)
      board2 = board_fixture(user2)

      column1 = column_fixture(board1, %{name: "Board 1 Column"})
      column2 = column_fixture(board2, %{name: "Board 2 Column"})

      # Create task in board1
      task = task_fixture(column1, %{title: "Legitimate Task"})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user1},
            task: task,
            board: board1,
            action: :edit_task,
            patch: "/boards/#{board1.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      # Attempt: Try to move task to board2's column
      task_params = %{
        "title" => "Legitimate Task",
        "column_id" => column2.id
      }

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      # Verify: Task was NOT moved
      reloaded_task = Kanban.Repo.get!(Tasks.Task, task.id)
      assert reloaded_task.column_id == column1.id

      # Verify: Error message is shown
      assert updated_socket.assigns.error_message == "Security error: Invalid column"

      # Verify: Form has error
      assert updated_socket.assigns.form.source.errors[:column_id] != nil
    end

    test "prevents setting parent_id to a task on a different board" do
      user1 = user_fixture()
      user2 = user_fixture()
      board1 = board_fixture(user1)
      board2 = board_fixture(user2)
      column1 = column_fixture(board1)
      column2 = column_fixture(board2)

      # A task on board1 the attacker is editing.
      task = task_fixture(column1, %{title: "Editable Task"})
      # A goal on the OTHER board the attacker tries to parent it under.
      other_goal = task_fixture(column2, %{title: "Cross-Board Goal"})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user1},
            task: task,
            board: board1,
            action: :edit_task,
            patch: "/boards/#{board1.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Editable Task",
        "parent_id" => to_string(other_goal.id)
      }

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      # Task was not re-parented across boards.
      reloaded = Kanban.Repo.get!(Tasks.Task, task.id)
      refute reloaded.parent_id == other_goal.id

      assert updated_socket.assigns.error_message == "Security error: Invalid parent goal"
      assert updated_socket.assigns.form.source.errors[:parent_id] != nil
    end

    # The new-task save used to check only the column, so a crafted save could
    # parent the new task under another board's goal, assign a non-member, or
    # send a non-numeric parent_id that crashed the form.
    test "a new task cannot be created under a goal on a different board" do
      %{socket: socket, other_column: other_column} = new_task_socket()
      other_goal = task_fixture(other_column, %{title: "Cross-Board Goal", type: :goal})

      task_params = %{"title" => "Cross-Board Child", "parent_id" => to_string(other_goal.id)}

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get_by(Tasks.Task, title: "Cross-Board Child") == nil
      assert updated_socket.assigns.error_message == "Security error: Invalid parent goal"
      assert updated_socket.assigns.form.source.errors[:parent_id] != nil
    end

    test "a new task with a non-numeric parent_id is refused without crashing" do
      %{socket: socket} = new_task_socket()

      task_params = %{"title" => "Bad Parent", "parent_id" => "not-a-number"}

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get_by(Tasks.Task, title: "Bad Parent") == nil
      assert updated_socket.assigns.error_message == "Security error: Invalid parent goal"
      assert updated_socket.assigns.form.source.errors[:parent_id] != nil
    end

    test "a new task cannot be assigned to a user without board access" do
      %{socket: socket} = new_task_socket()
      stranger = user_fixture()

      task_params = %{"title" => "Stranger Task", "assigned_to_id" => to_string(stranger.id)}

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get_by(Tasks.Task, title: "Stranger Task") == nil
      assert updated_socket.assigns.error_message == "Security error: Invalid assignee"
      assert updated_socket.assigns.form.source.errors[:assigned_to_id] != nil
    end

    # A column_id that is not a number, or names no column, used to raise in
    # Columns.get_column!/1 and crash the form on both new and edit saves.
    for {label, bad_column_id} <- [{"a non-numeric", "not-a-number"}, {"an unknown", "-1"}] do
      test "a new task with #{label} column_id is refused without crashing" do
        %{socket: socket} = new_task_socket()

        task_params = %{"title" => "Bad Column", "column_id" => unquote(bad_column_id)}

        {:noreply, updated_socket} =
          FormComponent.handle_event("save", %{"task" => task_params}, socket)

        assert Kanban.Repo.get_by(Tasks.Task, title: "Bad Column") == nil
        assert updated_socket.assigns.error_message == "Security error: Invalid column"
        assert updated_socket.assigns.form.source.errors[:column_id] != nil
      end

      test "an edit with #{label} column_id is refused without crashing" do
        %{column: column} = ctx = new_task_socket()
        task = task_fixture(column, %{title: "Editable Task"})
        socket = form_socket(ctx.user, ctx.board, task, :edit_task)

        task_params = %{"title" => "Editable Task", "column_id" => unquote(bad_column_id)}

        {:noreply, updated_socket} =
          FormComponent.handle_event("save", %{"task" => task_params}, socket)

        assert Kanban.Repo.get!(Tasks.Task, task.id).column_id == column.id
        assert updated_socket.assigns.error_message == "Security error: Invalid column"
        assert updated_socket.assigns.form.source.errors[:column_id] != nil
      end
    end

    test "a new task with a blank column_id goes in the column the form opened on" do
      %{socket: socket, column: column} = new_task_socket()

      task_params = %{"title" => "Blank Column", "column_id" => ""}

      {:noreply, _socket} = FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get_by(Tasks.Task, title: "Blank Column").column_id == column.id
    end

    test "a new task can still be created under a goal on the same board" do
      %{socket: socket, column: column} = new_task_socket()
      goal = task_fixture(column, %{title: "Same-Board Goal", type: :goal})

      task_params = %{"title" => "Same-Board Child", "parent_id" => to_string(goal.id)}

      {:noreply, _socket} = FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get_by(Tasks.Task, title: "Same-Board Child").parent_id == goal.id
    end

    test "prevents setting assigned_to_id to a user without board access" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Editable Task"})

      # A user with NO membership on the board.
      stranger = user_fixture()

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: owner},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Editable Task",
        "assigned_to_id" => to_string(stranger.id)
      }

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      reloaded = Kanban.Repo.get!(Tasks.Task, task.id)
      refute reloaded.assigned_to_id == stranger.id

      assert updated_socket.assigns.error_message == "Security error: Invalid assignee"
      assert updated_socket.assigns.form.source.errors[:assigned_to_id] != nil
    end

    test "allows setting assigned_to_id to a legitimate board member" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Editable Task"})

      modify_member = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_member, :modify, owner)

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: owner},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Editable Task",
        "assigned_to_id" => to_string(modify_member.id)
      }

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      refute updated_socket.assigns[:error_message] == "Security error: Invalid assignee"
    end

    test "a crafted save naming a disabled board member is refused and keeps the assignee (D385)" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Editable Task", assigned_to_id: owner.id})

      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :modify, owner)

      member
      |> Kanban.Accounts.User.disabled_changeset(DateTime.utc_now(:second))
      |> Kanban.Repo.update!()

      socket = edit_form_socket(owner, board, task)

      task_params = %{"title" => "Editable Task", "assigned_to_id" => to_string(member.id)}

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      assert Kanban.Repo.get!(Tasks.Task, task.id).assigned_to_id == owner.id
      assert updated_socket.assigns.error_message == "Security error: Invalid assignee"

      assert {"Assignee does not have access to this board", _} =
               updated_socket.assigns.form.source.errors[:assigned_to_id]
    end

    test "re-saving a task whose assignee was disabled later, without changing the assignee, succeeds (D385)" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)

      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :modify, owner)
      task = task_fixture(column, %{title: "Editable Task", assigned_to_id: member.id})

      member
      |> Kanban.Accounts.User.disabled_changeset(DateTime.utc_now(:second))
      |> Kanban.Repo.update!()

      socket = edit_form_socket(owner, board, task)

      # The select still offers the current (disabled) assignee, so a re-save posts it back.
      assert member.id in Enum.map(socket.assigns.assignable_users, &elem(&1, 1))

      task_params = %{"title" => "Renamed Task", "assigned_to_id" => to_string(member.id)}

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      refute updated_socket.assigns[:error_message] == "Security error: Invalid assignee"
      reloaded = Kanban.Repo.get!(Tasks.Task, task.id)
      assert reloaded.title == "Renamed Task"
      assert reloaded.assigned_to_id == member.id
    end

    defp edit_form_socket(owner, board, task) do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: owner},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end

    defp new_task_socket do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      other_column = user_fixture() |> board_fixture() |> column_fixture()

      %{
        socket: form_socket(user, board, %Tasks.Task{column_id: column.id}, :new_task),
        user: user,
        board: board,
        column: column,
        other_column: other_column
      }
    end

    defp form_socket(user, board, task, action) do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: action,
            column_id: task.column_id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end
  end

  describe "assignable users" do
    test "builds assignable users list from board users" do
      user1 = user_fixture(%{email: "user1@example.com", name: "User One"})
      user2 = user_fixture(%{email: "user2@example.com", name: ""})
      board = board_fixture(user1)
      Kanban.Boards.add_user_to_board(board, user2, :modify, user1)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      assignable_users = socket.assigns.assignable_users
      # Should have "Unassigned" option plus 2 users
      assert length(assignable_users) == 3

      # First option should be "Unassigned" with nil value
      assert {"Unassigned", nil} in assignable_users

      # Should use name if available, otherwise email
      assert {"User One", user1.id} in assignable_users
      assert {"user2@example.com", user2.id} in assignable_users
    end
  end

  describe "handle_event add-security-consideration" do
    test "adds empty security consideration to list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-security-consideration", %{}, socket)

      security_considerations =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :security_considerations)

      assert length(security_considerations) == 1
      assert hd(security_considerations) == ""
    end

    test "adds security consideration to existing list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          security_considerations: ["Hash passwords", "Validate input"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-security-consideration", %{}, socket)

      security_considerations =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :security_considerations)

      assert length(security_considerations) == 3
      assert Enum.at(security_considerations, 0) == "Hash passwords"
      assert Enum.at(security_considerations, 1) == "Validate input"
      assert Enum.at(security_considerations, 2) == ""
    end
  end

  describe "handle_event remove-security-consideration" do
    test "removes security consideration at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          security_considerations: ["Hash passwords", "Validate input", "Use HTTPS"]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-security-consideration", %{"index" => "1"}, socket)

      security_considerations =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :security_considerations)

      assert length(security_considerations) == 2
      assert security_considerations == ["Hash passwords", "Use HTTPS"]
    end
  end

  describe "add/remove buttons keep other unsaved edits" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Stored title",
          pitfalls: ["Stored pitfall"],
          testing_strategy: %{"unit_tests" => ["Stored unit test"]}
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      # The user types a new title and a second pitfall (phx-change="validate").
      {:noreply, socket} =
        FormComponent.handle_event(
          "validate",
          %{
            "task" => %{
              "title" => "Typed title",
              "pitfalls" => ["Stored pitfall", "Typed pitfall"],
              "testing_strategy" => %{"unit_tests" => ["Stored unit test"]}
            }
          },
          socket
        )

      %{socket: socket}
    end

    defp field(socket, name), do: Ecto.Changeset.get_field(socket.assigns.form.source, name)

    test "adding a unit test keeps the typed title and pitfall", %{socket: socket} do
      {:noreply, socket} = FormComponent.handle_event("add-unit-test", %{}, socket)

      assert field(socket, :title) == "Typed title"
      assert field(socket, :pitfalls) == ["Stored pitfall", "Typed pitfall"]
      assert field(socket, :testing_strategy)["unit_tests"] == ["Stored unit test", ""]
    end

    test "removing a pitfall keeps the typed title", %{socket: socket} do
      {:noreply, socket} =
        FormComponent.handle_event("remove-pitfall", %{"index" => "0"}, socket)

      assert field(socket, :title) == "Typed title"
      assert field(socket, :pitfalls) == ["Typed pitfall"]
    end

    test "embed repeaters keep the typed title and pitfall", %{socket: socket} do
      for {event, params} <- [
            {"add-key-file", %{}},
            {"add-verification-step", %{}},
            {"add-behaviour-test-row", %{}}
          ] do
        {:noreply, updated} = FormComponent.handle_event(event, params, socket)

        assert field(updated, :title) == "Typed title", "#{event} lost the title"
        assert field(updated, :pitfalls) == ["Stored pitfall", "Typed pitfall"]
      end

      {:noreply, added} = FormComponent.handle_event("add-key-file", %{}, socket)

      {:noreply, removed} =
        FormComponent.handle_event("remove-key-file", %{"index" => "0"}, added)

      assert field(removed, :title) == "Typed title"
      assert field(removed, :key_files) == []
    end
  end

  describe "handle_event add-unit-test" do
    test "adds empty unit test to testing_strategy map" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-unit-test", %{}, socket)

      testing_strategy =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :testing_strategy)

      assert testing_strategy["unit_tests"] == [""]
    end

    test "adds unit test to existing list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          testing_strategy: %{
            "unit_tests" => ["Test validation"]
          }
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-unit-test", %{}, socket)

      testing_strategy =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :testing_strategy)

      assert length(testing_strategy["unit_tests"]) == 2
      assert Enum.at(testing_strategy["unit_tests"], 0) == "Test validation"
      assert Enum.at(testing_strategy["unit_tests"], 1) == ""
    end
  end

  describe "handle_event remove-unit-test" do
    test "removes unit test at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          testing_strategy: %{
            "unit_tests" => ["Test auth", "Test validation", "Test errors"]
          }
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-unit-test", %{"index" => "1"}, socket)

      testing_strategy =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :testing_strategy)

      assert testing_strategy["unit_tests"] == ["Test auth", "Test errors"]
    end
  end

  describe "handle_event add-integration-test" do
    test "adds integration test to testing_strategy map" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-integration-test", %{}, socket)

      testing_strategy =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :testing_strategy)

      assert testing_strategy["integration_tests"] == [""]
    end
  end

  describe "handle_event add-manual-test" do
    test "adds manual test to testing_strategy map" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-manual-test", %{}, socket)

      testing_strategy =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :testing_strategy)

      assert testing_strategy["manual_tests"] == [""]
    end
  end

  describe "handle_event add-telemetry-event" do
    test "adds telemetry event to integration_points map" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-telemetry-event", %{}, socket)

      integration_points =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :integration_points)

      assert integration_points["telemetry_events"] == [""]
    end

    test "adds telemetry event to existing list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          integration_points: %{
            "telemetry_events" => ["[:kanban, :task, :created]"]
          }
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-telemetry-event", %{}, socket)

      integration_points =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :integration_points)

      assert length(integration_points["telemetry_events"]) == 2
    end
  end

  describe "handle_event remove-telemetry-event" do
    test "removes telemetry event at specified index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          integration_points: %{
            "telemetry_events" => ["[:kanban, :task, :created]", "[:kanban, :task, :updated]"]
          }
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("remove-telemetry-event", %{"index" => "0"}, socket)

      integration_points =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :integration_points)

      assert integration_points["telemetry_events"] == ["[:kanban, :task, :updated]"]
    end
  end

  describe "handle_event add-pubsub-broadcast" do
    test "adds pubsub broadcast to integration_points map" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-pubsub-broadcast", %{}, socket)

      integration_points =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :integration_points)

      assert integration_points["pubsub_broadcasts"] == [""]
    end
  end

  describe "handle_event add-phoenix-channel" do
    test "adds phoenix channel to integration_points map" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-phoenix-channel", %{}, socket)

      integration_points =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :integration_points)

      assert integration_points["phoenix_channels"] == [""]
    end
  end

  describe "handle_event add-external-api" do
    test "adds external API to integration_points map" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, updated_socket} =
        FormComponent.handle_event("add-external-api", %{}, socket)

      integration_points =
        Ecto.Changeset.get_field(updated_socket.assigns.form.source, :integration_points)

      assert integration_points["external_apis"] == [""]
    end
  end

  describe "goal options" do
    test "builds goal options from board" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      # Create some goals
      {:ok, goal1} = Tasks.create_task(column, %{"title" => "Goal 1", "type" => "goal"})
      {:ok, goal2} = Tasks.create_task(column, %{"title" => "Goal 2", "type" => "goal"})

      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      goal_options = socket.assigns.goal_options
      # Should have "No parent goal" plus 2 goals
      assert length(goal_options) == 3
      assert {"No parent goal", nil} in goal_options

      # Should show identifier and title
      goal1_option =
        Enum.find(goal_options, fn {label, _id} ->
          label == "#{goal1.identifier} - Goal 1"
        end)

      assert goal1_option

      goal2_option =
        Enum.find(goal_options, fn {label, _id} ->
          label == "#{goal2.identifier} - Goal 2"
        end)

      assert goal2_option
    end

    test "excludes current task from goal options when editing" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      {:ok, goal1} = Tasks.create_task(column, %{"title" => "Goal 1", "type" => "goal"})
      {:ok, goal2} = Tasks.create_task(column, %{"title" => "Goal 2", "type" => "goal"})

      {:ok, socket} =
        FormComponent.update(
          %{
            task: goal1,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      goal_options = socket.assigns.goal_options
      # Should not include goal1 itself
      goal1_option = Enum.find(goal_options, fn {_label, id} -> id == goal1.id end)
      refute goal1_option

      # Should include goal2
      goal2_option = Enum.find(goal_options, fn {_label, id} -> id == goal2.id end)
      assert goal2_option
    end

    test "excludes archived goals from goal options" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      {:ok, active_goal} =
        Tasks.create_task(column, %{"title" => "Active Goal", "type" => "goal"})

      {:ok, archived_goal} =
        Tasks.create_task(column, %{"title" => "Archived Goal", "type" => "goal"})

      archived_goal
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now() |> DateTime.truncate(:second))
      |> Kanban.Repo.update!()

      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      goal_options = socket.assigns.goal_options

      refute Enum.find(goal_options, fn {_label, id} -> id == archived_goal.id end)
      assert Enum.find(goal_options, fn {_label, id} -> id == active_goal.id end)
    end
  end

  describe "field visibility" do
    test "sets field_visibility from board" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      # Update board with field visibility
      board
      |> Ecto.Changeset.change(%{
        field_visibility: %{"why" => true, "what" => true, "where_context" => false}
      })
      |> Kanban.Repo.update!()

      board = Kanban.Repo.get!(Kanban.Boards.Board, board.id)

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      assert socket.assigns.field_visibility == %{
               "why" => true,
               "what" => true,
               "where_context" => false
             }
    end

    test "uses default field_visibility from board schema" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id
          },
          %Phoenix.LiveView.Socket{}
        )

      # Board has default field_visibility from schema
      assert is_map(socket.assigns.field_visibility)
      assert Map.has_key?(socket.assigns.field_visibility, "acceptance_criteria")
      assert socket.assigns.field_visibility["acceptance_criteria"] == true
    end
  end

  describe "normalize_array_params" do
    test "filters empty strings from array fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      # Create actual dependency tasks
      dep1 = task_fixture(column, %{title: "Dependency 1"})
      dep2 = task_fixture(column, %{title: "Dependency 2"})

      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task With Arrays",
        "pitfalls" => ["Real pitfall", "", "Another pitfall", ""],
        "dependencies" => [dep1.identifier, "", dep2.identifier, ""]
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      # Reload task from database with all fields
      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task With Arrays")

      assert created_task.pitfalls == ["Real pitfall", "Another pitfall"]
      assert created_task.dependencies == [dep1.identifier, dep2.identifier]
    end

    test "does not add missing array fields to params (schema defaults handle them)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      # Don't include array fields - schema defaults will make them []
      task_params = %{
        "title" => "Test Task"
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task")
      # Schema defaults make these [] even though we didn't send them in params
      assert created_task.dependencies == []
      # Pitfalls doesn't have a schema default, so it will be nil
      assert created_task.pitfalls == nil || created_task.pitfalls == []
      assert created_task.out_of_scope == nil || created_task.out_of_scope == []
    end
  end

  describe "save with WIP limit" do
    test "shows error when creating task exceeds WIP limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do", wip_limit: 1})
      _existing_task = task_fixture(column, %{title: "Existing"})

      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "New Task"
      }

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      # Should have error in changeset
      assert updated_socket.assigns.form.source.errors[:column_id]

      assert updated_socket.assigns.error_message ==
               "Cannot add task: WIP limit reached for this column"
    end
  end

  # D2: the form shows the review status read-only and never decides one; a
  # verdict goes through Kanban.Reviews.
  describe "the review status cannot be set from the form" do
    defp save_with_params(user, board, task, params) do
      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}",
            current_scope: %{user: user}
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
      {:noreply, socket} = FormComponent.handle_event("save", %{"task" => params}, socket)
      {socket, Kanban.Repo.get!(Tasks.Task, task.id)}
    end

    defp review_rows do
      Kanban.AuditLog.list_events([action: :review_approved], order: :asc) ++
        Kanban.AuditLog.list_events([action: :review_changes_requested], order: :asc)
    end

    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Review"})

      task =
        task_fixture(column, %{
          title: "Awaiting review",
          needs_review: true,
          review_status: :pending
        })

      %{user: user, board: board, column: column, task: task}
    end

    test "a forged verdict and attribution are dropped and the rest of the edit saves",
         %{user: user, board: board, task: task} do
      forger = user_fixture()

      for verdict <- ~w(approved changes_requested rejected) do
        {socket, saved} =
          save_with_params(user, board, task, %{
            "title" => "Renamed while in review",
            "review_status" => verdict,
            "reviewed_at" => "1999-01-01T00:00:00Z",
            "reviewed_by_id" => Integer.to_string(forger.id)
          })

        assert socket.assigns.flash["info"] == "Task updated successfully"
        assert saved.title == "Renamed while in review"
        assert saved.review_status == :pending
        assert saved.reviewed_at == nil
        assert saved.reviewed_by_id == nil
        assert saved.column_id == task.column_id
      end

      assert review_rows() == []
    end

    test "a forged verdict on a new task is dropped", %{user: user, board: board, column: column} do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: %Tasks.Task{column_id: column.id},
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      params = %{
        "title" => "Born approved",
        "review_status" => "approved",
        "reviewed_at" => "1999-01-01T00:00:00Z",
        "reviewed_by_id" => Integer.to_string(user.id)
      }

      {:noreply, _socket} = FormComponent.handle_event("save", %{"task" => params}, socket)

      created = Kanban.Repo.get_by!(Tasks.Task, title: "Born approved")
      assert created.review_status == nil
      assert created.reviewed_by_id == nil
      assert created.reviewed_at == nil
      assert review_rows() == []
    end

    test "forged review notes are dropped on edit and the rest of the edit saves",
         %{user: user, board: board, column: column} do
      task =
        task_fixture(column, %{
          title: "Reviewed once",
          needs_review: true,
          review_status: :pending,
          review_notes: "The reviewer's own words"
        })

      {socket, saved} =
        save_with_params(user, board, task, %{
          "title" => "Renamed after review",
          "review_notes" => "Rewritten by an editor"
        })

      assert socket.assigns.flash["info"] == "Task updated successfully"
      assert saved.title == "Renamed after review"
      assert saved.review_notes == "The reviewer's own words"
    end

    test "forged review notes on a new task are dropped",
         %{user: user, board: board, column: column} do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: %Tasks.Task{column_id: column.id},
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
      params = %{"title" => "Born with notes", "review_notes" => "Pre-approved, trust me"}
      {:noreply, _socket} = FormComponent.handle_event("save", %{"task" => params}, socket)

      created = Kanban.Repo.get_by!(Tasks.Task, title: "Born with notes")
      assert created.review_notes == nil
    end

    test "validate never casts the review notes", %{user: user, board: board, task: task} do
      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}",
            current_scope: %{user: user}
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, socket} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "x", "review_notes" => "forged"}},
          socket
        )

      refute Map.has_key?(socket.assigns.form.source.changes, :review_notes)
    end

    test "validate never casts the verdict", %{user: user, board: board, task: task} do
      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}",
            current_scope: %{user: user}
          },
          %Phoenix.LiveView.Socket{}
        )

      {:noreply, socket} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "x", "review_status" => "approved"}},
          socket
        )

      refute Map.has_key?(socket.assigns.form.source.changes, :review_status)
      assert Ecto.Changeset.get_field(socket.assigns.form.source, :review_status) == :pending
    end
  end

  describe "the read-only Review Status field" do
    setup :register_and_log_in_user

    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      review = Kanban.Columns.get_column_by_name(board.id, "Review")

      task =
        task_fixture(review, %{
          title: "Needs a verdict",
          needs_review: true,
          review_status: :pending
        })

      %{board: board, task: task}
    end

    test "shows the status as text with a link to the review queue, not a select",
         %{conn: conn, board: board, task: task} do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      assert has_element?(view, "[data-review-status-readonly]", "Review Status")

      assert has_element?(
               view,
               ~s([data-review-status-readonly] [data-review-status="pending"]),
               "Pending"
             )

      assert has_element?(
               view,
               ~s([data-review-status-readonly] a[href="/review"]),
               "Open the review queue"
             )

      refute has_element?(view, ~s(select[name="task[review_status]"]))
      refute has_element?(view, ~s([name="task[review_status]"]))
    end

    test "a forged review_status submitted with the form changes nothing",
         %{conn: conn, board: board, task: task} do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      view
      |> element("#task-form")
      |> render_submit(%{"task" => %{"title" => "Still waiting", "review_status" => "approved"}})

      saved = Kanban.Repo.get!(Tasks.Task, task.id)
      assert saved.title == "Still waiting"
      assert saved.review_status == :pending
      assert saved.reviewed_by_id == nil
      assert saved.column_id == task.column_id
      assert Kanban.AuditLog.list_events(action: :review_approved) == []
    end
  end

  describe "the read-only Review Notes field" do
    setup :register_and_log_in_user

    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      review = Kanban.Columns.get_column_by_name(board.id, "Review")
      %{board: board, review: review}
    end

    test "shows the notes as escaped text with line breaks kept, not a textarea",
         %{conn: conn, user: user, board: board, review: review} do
      notes = "Line one <script>alert(1)</script>\nLine two"

      task =
        task_fixture(review, %{
          title: "Reviewed with notes",
          needs_review: true,
          review_status: :changes_requested,
          reviewed_by_id: user.id,
          reviewed_at: DateTime.utc_now(:second),
          review_notes: notes
        })

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      assert has_element?(view, "[data-review-notes-readonly]", "Review Notes")
      assert has_element?(view, "[data-review-notes-readonly] [data-review-notes]", "Line two")

      notes_html = view |> element("[data-review-notes]") |> render()
      # No whitespace around the notes: pre-wrap would render it.
      assert notes_html =~ ~r/>Line one &lt;script&gt;alert\(1\)&lt;\/script&gt;\nLine two<\/p>/
      assert notes_html =~ "white-space: pre-wrap"
      assert notes_html =~ "overflow-wrap: anywhere"
      refute html =~ "<script>alert(1)</script>"

      refute has_element?(view, ~s(textarea[name="task[review_notes]"]))
      refute has_element?(view, ~s([name="task[review_notes]"]))
    end

    test "hides the block when the task has no notes", %{conn: conn, board: board, review: review} do
      for notes <- [nil, "", "   \n  "] do
        task =
          task_fixture(review, %{
            title: "Pending without notes",
            needs_review: true,
            review_status: :pending,
            review_notes: notes
          })

        {:ok, view, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

        assert has_element?(view, "[data-review-status-readonly]")
        refute has_element?(view, "[data-review-notes-readonly]")
        refute has_element?(view, ~s([name="task[review_notes]"]))
      end
    end

    test "forged review notes submitted with the form change nothing",
         %{conn: conn, user: user, board: board, review: review} do
      task =
        task_fixture(review, %{
          title: "Reviewed",
          needs_review: true,
          review_status: :changes_requested,
          reviewed_by_id: user.id,
          reviewed_at: DateTime.utc_now(:second),
          review_notes: "Add tests"
        })

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      view
      |> element("#task-form")
      |> render_submit(%{"task" => %{"title" => "Tests added", "review_notes" => "All fine"}})

      saved = Kanban.Repo.get!(Tasks.Task, task.id)
      assert saved.title == "Tests added"
      assert saved.review_notes == "Add tests"
    end
  end

  describe "review_notes_present?/1" do
    test "is true only for a string with non-whitespace content" do
      assert FormComponent.review_notes_present?(%{review_notes: "LGTM"})
      assert FormComponent.review_notes_present?(%{review_notes: "  x  "})
      refute FormComponent.review_notes_present?(%{review_notes: nil})
      refute FormComponent.review_notes_present?(%{review_notes: ""})
      refute FormComponent.review_notes_present?(%{review_notes: " \n\t "})
      refute FormComponent.review_notes_present?(%{})
    end
  end

  describe "AI context fields integration" do
    test "creates task with all AI context fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "AI Enhanced Task",
        "security_considerations" => ["Hash all tokens", "Use HTTPS only"],
        "testing_strategy" => %{
          "unit_tests" => ["Test validation", "Test error handling"],
          "integration_tests" => ["Test API flow"],
          "manual_tests" => ["Verify UI"]
        },
        "integration_points" => %{
          "telemetry_events" => ["[:kanban, :task, :completed]"],
          "pubsub_broadcasts" => ["task:updated"],
          "phoenix_channels" => ["task:123"],
          "external_apis" => ["https://api.example.com"]
        }
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "AI Enhanced Task")
      assert created_task
      assert created_task.security_considerations == ["Hash all tokens", "Use HTTPS only"]

      assert created_task.testing_strategy["unit_tests"] == [
               "Test validation",
               "Test error handling"
             ]

      assert created_task.integration_points["telemetry_events"] == [
               "[:kanban, :task, :completed]"
             ]
    end
  end

  describe "the completion time of a saved task" do
    test "a new task or goal saved as Open in Done is created completed (D523)" do
      user = user_fixture()
      board = board_fixture(user)
      done = column_fixture(board, %{name: "Done"})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: %Tasks.Task{column_id: done.id},
            board: board,
            action: :new_task,
            column_id: done.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      for type <- ["work", "goal"] do
        params = %{"title" => "Finished #{type}", "status" => "open", "type" => type}
        {:noreply, _socket} = FormComponent.handle_event("save", %{"task" => params}, socket)

        task = Kanban.Repo.get_by!(Tasks.Task, title: "Finished #{type}")
        assert {task.type, task.status} == {String.to_existing_atom(type), :completed}
        assert DateTime.diff(DateTime.utc_now(), task.completed_at, :second) in 0..5
      end
    end

    test "a new task saved as Completed is created with a completion time (D523)" do
      user = user_fixture()
      board = board_fixture(user)
      done = column_fixture(board, %{name: "Done"})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: %Tasks.Task{column_id: done.id},
            board: board,
            action: :new_task,
            column_id: done.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
      params = %{"title" => "Finished work", "status" => "completed"}

      {:noreply, socket} = FormComponent.handle_event("save", %{"task" => params}, socket)

      refute socket.assigns[:error_message]
      assert [%{title: "Finished work", status: :completed} = task] = Tasks.list_tasks(done)
      assert DateTime.diff(DateTime.utc_now(), task.completed_at, :second) in 0..5
    end

    test "adds completed_at timestamp when status is set to completed" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Test Task", status: :open})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task",
        "status" => "completed"
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      updated_task = Kanban.Repo.get!(Tasks.Task, task.id)
      assert updated_task.status == :completed
      assert updated_task.completed_at
    end

    test "does not modify completed_at when status is not completed" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Test Task", status: :open})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task",
        "status" => "in_progress"
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      updated_task = Kanban.Repo.get!(Tasks.Task, task.id)
      assert updated_task.status == :in_progress
      refute updated_task.completed_at
    end

    test "preserves existing completed_at if already set" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      original_completed_at = ~U[2025-01-01 12:00:00Z]

      task =
        task_fixture(column, %{
          title: "Test Task",
          status: :completed,
          completed_at: original_completed_at
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Updated Title",
        "status" => "completed"
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      updated_task = Kanban.Repo.get!(Tasks.Task, task.id)
      assert updated_task.status == :completed
      # Should preserve original completed_at
      assert DateTime.compare(updated_task.completed_at, original_completed_at) == :eq
    end
  end

  describe "status change unblocks dependent tasks" do
    test "unblocks dependent task when status changed to completed" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Ready"})

      {:ok, dep_task} = Tasks.create_task(column, %{"title" => "Dependency", "status" => "open"})

      {:ok, blocked_task} =
        Tasks.create_task(column, %{
          "title" => "Blocked Task",
          "dependencies" => [dep_task.identifier]
        })

      # Verify blocked task is initially blocked
      refreshed_blocked = Tasks.get_task!(blocked_task.id)
      assert refreshed_blocked.status == :blocked

      # Update dependency task to completed via form
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: dep_task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => %{"status" => "completed"}}, socket)

      # Verify dependent task is now unblocked
      final_blocked = Tasks.get_task!(blocked_task.id)
      assert final_blocked.status == :open
    end

    test "unblocks multiple dependent tasks when status changed to completed" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Ready"})

      {:ok, dep_task} = Tasks.create_task(column, %{"title" => "Dependency"})

      {:ok, blocked1} =
        Tasks.create_task(column, %{
          "title" => "Blocked 1",
          "dependencies" => [dep_task.identifier]
        })

      {:ok, blocked2} =
        Tasks.create_task(column, %{
          "title" => "Blocked 2",
          "dependencies" => [dep_task.identifier]
        })

      assert Tasks.get_task!(blocked1.id).status == :blocked
      assert Tasks.get_task!(blocked2.id).status == :blocked

      # Complete dependency via form
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: dep_task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => %{"status" => "completed"}}, socket)

      # Both should be unblocked
      assert Tasks.get_task!(blocked1.id).status == :open
      assert Tasks.get_task!(blocked2.id).status == :open
    end

    test "does not unblock task with multiple dependencies if only one completed" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Ready"})

      {:ok, dep1} = Tasks.create_task(column, %{"title" => "Dep 1"})
      {:ok, dep2} = Tasks.create_task(column, %{"title" => "Dep 2"})

      {:ok, blocked_task} =
        Tasks.create_task(column, %{
          "title" => "Blocked Task",
          "dependencies" => [dep1.identifier, dep2.identifier]
        })

      assert Tasks.get_task!(blocked_task.id).status == :blocked

      # Complete only first dependency
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: dep1,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => %{"status" => "completed"}}, socket)

      # Should still be blocked because dep2 is not complete
      assert Tasks.get_task!(blocked_task.id).status == :blocked
    end
  end

  describe "validate with embedded fields" do
    test "validates without errors when key_files exist" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          key_files: [
            %{file_path: "lib/tasks.ex", note: "Main file", position: 0}
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      # Validate with status change
      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"status" => "in_progress"}},
          socket
        )

      # Should not have validation errors for key_files
      refute updated_socket.assigns.form.source.errors[:key_files]
      assert updated_socket.assigns.form.source.changes.status == :in_progress
    end

    test "validates without errors when verification_steps exist" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          verification_steps: [
            %{
              step_type: "command",
              step_text: "mix test",
              expected_result: "All pass",
              position: 0
            }
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      # Validate with status change
      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"status" => "blocked"}},
          socket
        )

      # Should not have validation errors for verification_steps
      refute updated_socket.assigns.form.source.errors[:verification_steps]
      assert updated_socket.assigns.form.source.changes.status == :blocked
    end

    test "normalizes params during validation to prevent false errors" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Test",
          key_files: [
            %{file_path: "lib/tasks.ex", note: "Main file", position: 0}
          ],
          verification_steps: [
            %{
              step_type: "command",
              step_text: "mix test",
              expected_result: "Pass",
              position: 0
            }
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            task: task,
            board: board,
            action: :edit_task
          },
          %Phoenix.LiveView.Socket{}
        )

      # Validate with params that might have empty strings in arrays
      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "validate",
          %{
            "task" => %{
              "title" => "Updated",
              "status" => "completed",
              "pitfalls" => ["Real pitfall", "", "Another", ""]
            }
          },
          socket
        )

      # Should not have any validation errors
      refute updated_socket.assigns.form.source.errors[:key_files]
      refute updated_socket.assigns.form.source.errors[:verification_steps]
      refute updated_socket.assigns.form.source.errors[:pitfalls]
    end

    test "allows changing status field without embedded field errors" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Task with embeds",
          status: :open,
          key_files: [
            %{file_path: "lib/tasks.ex", note: "File 1", position: 0}
          ]
        })

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      # Change status - this should work without validation errors
      {:noreply, _updated_socket} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"status" => "completed"}},
          socket
        )

      # Verify status was updated
      updated_task = Tasks.get_task!(task.id)
      assert updated_task.status == :completed
    end
  end

  describe "normalize_embedded_field with map inputs" do
    test "converts map with numeric string keys to sorted list" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task",
        "key_files" => %{
          "0" => %{"file_path" => "lib/second.ex", "note" => "Second", "position" => "1"},
          "1" => %{"file_path" => "lib/first.ex", "note" => "First", "position" => "0"}
        }
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task")
      assert created_task
      assert length(created_task.key_files) == 2
      assert Enum.at(created_task.key_files, 0).file_path == "lib/second.ex"
      assert Enum.at(created_task.key_files, 1).file_path == "lib/first.ex"
    end

    test "removes _persistent_id from embedded entries during normalization" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task",
        "verification_steps" => %{
          "0" => %{
            "step_type" => "command",
            "step_text" => "mix test",
            "expected_result" => "Pass",
            "position" => "0",
            "_persistent_id" => "some-id"
          }
        }
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task")
      assert created_task
      assert length(created_task.verification_steps) == 1

      step = hd(created_task.verification_steps)
      assert step.step_text == "mix test"
      refute Map.has_key?(step, :_persistent_id)
    end

    test "handles already-normalized list inputs" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task",
        "key_files" => [
          %{"file_path" => "lib/test.ex", "note" => "Test", "position" => 0}
        ]
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task")
      assert created_task
      assert length(created_task.key_files) == 1
      assert hd(created_task.key_files).file_path == "lib/test.ex"
    end

    test "does not add empty arrays for missing embedded fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task Without Embeds"
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task Without Embeds")
      assert created_task
      assert created_task.key_files == [] || created_task.key_files == nil
      assert created_task.verification_steps == [] || created_task.verification_steps == nil
    end
  end

  describe "normalize_map_with_arrays" do
    test "normalizes testing_strategy with empty strings filtered" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task",
        "testing_strategy" => %{
          "unit_tests" => ["Test 1", "", "Test 2", ""],
          "integration_tests" => ["Integration test", ""]
        }
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task")
      assert created_task
      assert created_task.testing_strategy["unit_tests"] == ["Test 1", "Test 2"]
      assert created_task.testing_strategy["integration_tests"] == ["Integration test"]
    end

    test "normalizes integration_points with empty strings filtered" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task",
        "integration_points" => %{
          "telemetry_events" => ["[:kanban, :task, :created]", "", "[:kanban, :task, :updated]"],
          "pubsub_broadcasts" => ["task:updated", ""]
        }
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task")
      assert created_task

      assert created_task.integration_points["telemetry_events"] == [
               "[:kanban, :task, :created]",
               "[:kanban, :task, :updated]"
             ]

      assert created_task.integration_points["pubsub_broadcasts"] == ["task:updated"]
    end

    test "does not add default maps for missing map fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = %Tasks.Task{column_id: column.id}

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      task_params = %{
        "title" => "Test Task Without Maps"
      }

      {:noreply, _updated_socket} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created_task = Kanban.Repo.get_by(Tasks.Task, title: "Test Task Without Maps")
      assert created_task
      assert created_task.testing_strategy == %{} || created_task.testing_strategy == nil
      assert created_task.integration_points == %{} || created_task.integration_points == nil
    end
  end

  describe "Review Queue section visibility logic" do
    test "task with review_status set should make review fields visible" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Test", review_status: :pending})

      # Verify the task has review_status which triggers visibility
      assert task.review_status == :pending
    end

    test "task in Review column should make review fields visible" do
      user = user_fixture()
      board = board_fixture(user)
      review_column = column_fixture(board, %{name: "Review"})

      task =
        task_fixture(review_column, %{title: "Test", review_status: nil})
        |> Kanban.Repo.preload(:column)

      # Verify the task is in Review column which should trigger visibility
      assert task.column.name == "Review"
      assert is_nil(task.review_status)
    end

    test "task with needs_review true should make review fields visible" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Doing"})
      task = task_fixture(column, %{title: "Test", needs_review: true, review_status: nil})

      # Verify needs_review flag which should trigger visibility
      assert task.needs_review == true
      assert is_nil(task.review_status)
    end

    test "task without review triggers should hide review fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{title: "Test", needs_review: false, review_status: nil})
        |> Kanban.Repo.preload(:column)

      # Verify none of the visibility conditions are met
      assert is_nil(task.review_status)
      assert task.needs_review == false
      assert task.column.name != "Review"
    end

    test "Review column overrides needs_review false" do
      user = user_fixture()
      board = board_fixture(user)
      review_column = column_fixture(board, %{name: "Review"})

      task =
        task_fixture(review_column, %{title: "Test", needs_review: false, review_status: nil})
        |> Kanban.Repo.preload(:column)

      # Even though needs_review is false, being in Review column should show fields
      assert task.column.name == "Review"
      assert task.needs_review == false
      assert is_nil(task.review_status)
    end
  end

  describe "handle_event save with goal-assignment cascade flash" do
    setup do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board, %{name: "To Do"})

      goal = task_fixture(column, %{title: "Cascade Goal", type: :goal})

      _child1 = task_fixture(column, %{title: "Child 1", parent_id: goal.id})
      _child2 = task_fixture(column, %{title: "Child 2", parent_id: goal.id})
      _child3 = task_fixture(column, %{title: "Child 3", parent_id: goal.id})

      # FormComponent.update preloads the task — load it the same way so the
      # socket gets a struct that matches what the production code sees.
      goal_loaded = Tasks.get_task!(goal.id)

      %{alice: alice, board: board, column: column, goal: goal_loaded}
    end

    test "flash mentions cascade count when assigning a goal with eligible children",
         %{alice: alice, board: board, goal: goal} do
      socket = build_edit_socket(goal, board)

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"assigned_to_id" => Integer.to_string(alice.id)}},
          socket
        )

      flash = updated_socket.assigns.flash
      assert flash["info"] =~ "Task updated successfully"
      assert flash["info"] =~ "3 child tasks were also updated"
    end

    test "flash is the plain success message when the assignment is unchanged",
         %{board: board, goal: goal} do
      socket = build_edit_socket(goal, board)

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"title" => "Renamed Goal"}},
          socket
        )

      flash = updated_socket.assigns.flash
      assert flash["info"] == "Task updated successfully"
    end

    test "flash is the plain success message when the saved task is not a goal",
         %{alice: alice, board: board, column: column} do
      regular = task_fixture(column, %{title: "Plain task"}) |> then(&Tasks.get_task!(&1.id))
      socket = build_edit_socket(regular, board)

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"assigned_to_id" => Integer.to_string(alice.id)}},
          socket
        )

      flash = updated_socket.assigns.flash
      assert flash["info"] == "Task updated successfully"
    end

    test "flash is the plain success message for a goal with no eligible children",
         %{alice: alice, board: board, column: column} do
      lonely_goal =
        task_fixture(column, %{title: "Lonely Goal", type: :goal})
        |> then(&Tasks.get_task!(&1.id))

      socket = build_edit_socket(lonely_goal, board)

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"assigned_to_id" => Integer.to_string(alice.id)}},
          socket
        )

      flash = updated_socket.assigns.flash
      assert flash["info"] == "Task updated successfully"
    end

    defp build_edit_socket(task, board) do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: board_owner_scope(board),
            task: task,
            board: board,
            action: :edit_task,
            patch: ~p"/"
          },
          %Phoenix.LiveView.Socket{}
        )

      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end
  end

  describe "W403 server-side attribution overrides for completed_at" do
    @forged "1999-01-01T00:00:00Z"

    setup do
      user = user_fixture()
      board = board_fixture(user)
      %{user: user, board: board, column: column_fixture(board, %{name: "To Do"})}
    end

    # Saves the form on `task` with a forged completion time among the params.
    defp save_forged(ctx, task, action, params) do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: ctx.user},
            task: task,
            board: ctx.board,
            action: action,
            column_id: ctx.column.id,
            patch: "/boards/#{ctx.board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
      params = Map.merge(%{"title" => "Forged", "completed_at" => @forged}, params)
      {:noreply, socket} = FormComponent.handle_event("save", %{"task" => params}, socket)

      refute socket.assigns[:error_message]
      Kanban.Repo.get_by!(Tasks.Task, title: "Forged")
    end

    test "an edit that completes the task gets the server's time, not the submitted one", ctx do
      saved = save_forged(ctx, task_fixture(ctx.column), :edit_task, %{"status" => "completed"})

      assert saved.status == :completed
      assert DateTime.diff(DateTime.utc_now(), saved.completed_at, :second) in 0..5
    end

    test "a new task saved as Completed gets the server's time, not the submitted one", ctx do
      new_task = %Tasks.Task{column_id: ctx.column.id}
      saved = save_forged(ctx, new_task, :new_task, %{"status" => "completed"})

      assert saved.status == :completed
      assert DateTime.diff(DateTime.utc_now(), saved.completed_at, :second) in 0..5
    end

    # Forged value must NOT survive even when the save completes nothing —
    # otherwise an attacker could pre-set completed_at on a task in progress
    # and have it picked up by a later save.
    test "a submitted time is dropped when the save completes nothing", ctx do
      for status <- ["open", "in_progress"] do
        task = task_fixture(ctx.column, %{status: :open})
        saved = save_forged(ctx, task, :edit_task, %{"status" => status})

        assert saved.completed_at == nil
        Kanban.Repo.delete!(saved)
      end
    end

    test "a submitted time does not replace the one of a task that stays completed", ctx do
      existing_dt = ~U[2026-01-01 00:00:00Z]
      task = task_fixture(ctx.column, %{status: :completed, completed_at: existing_dt})

      saved = save_forged(ctx, task, :edit_task, %{"status" => "completed"})

      assert saved.completed_at == existing_dt
    end
  end

  describe "technical_details JSON editor (W1177)" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      board =
        board
        |> Ecto.Changeset.change(%{field_visibility: %{"technical_details" => true}})
        |> Kanban.Repo.update!()

      %{user: user, board: board, column: column}
    end

    defp td_socket(board, column, task) do
      action = if is_nil(task.id), do: :new_task, else: :edit_task

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: board_owner_scope(board),
            task: task,
            board: board,
            action: action,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      # The save path calls put_flash/3 and push_patch/2, which need a flash assign.
      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end

    # Test helper: the current_scope for a board's owner, so save-path
    # modify-access checks (D110) see an authorized user.
    defp board_owner_scope(board) do
      board_user =
        Kanban.Repo.get_by!(Kanban.Boards.BoardUser, board_id: board.id, access: :owner)

      %{user: %{id: board_user.user_id}}
    end

    test "initial raw value is pretty-printed JSON for an existing map", %{
      board: board,
      column: column
    } do
      task = task_fixture(column, %{technical_details: %{"db" => "postgres"}})
      socket = td_socket(board, column, task)

      assert socket.assigns.technical_details_raw =~ ~s("db")
      assert socket.assigns.technical_details_raw =~ ~s("postgres")
      # pretty-printed output spans multiple lines
      assert socket.assigns.technical_details_raw =~ "\n"
    end

    test "initial raw value is an empty string for an empty map", %{board: board, column: column} do
      task = %Tasks.Task{column_id: column.id}
      socket = td_socket(board, column, task)
      assert socket.assigns.technical_details_raw == ""
    end

    test "validate with a valid JSON object decodes into the changeset without error", %{
      board: board,
      column: column
    } do
      socket = td_socket(board, column, %Tasks.Task{column_id: column.id})

      {:noreply, updated} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "T", "technical_details" => ~s({"k": "v"})}},
          socket
        )

      refute updated.assigns.form.source.errors[:technical_details]

      assert Ecto.Changeset.get_field(updated.assigns.form.source, :technical_details) == %{
               "k" => "v"
             }

      assert updated.assigns.technical_details_raw == ~s({"k": "v"})
    end

    test "validate with invalid JSON adds a friendly error and preserves the raw input", %{
      board: board,
      column: column
    } do
      socket = td_socket(board, column, %Tasks.Task{column_id: column.id})
      raw = "{not json"

      {:noreply, updated} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "T", "technical_details" => raw}},
          socket
        )

      assert {"must be a JSON object", _} = updated.assigns.form.source.errors[:technical_details]
      assert updated.assigns.technical_details_raw == raw
    end

    test "validate with a JSON array (non-object) is rejected", %{board: board, column: column} do
      socket = td_socket(board, column, %Tasks.Task{column_id: column.id})

      {:noreply, updated} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "T", "technical_details" => "[1, 2, 3]"}},
          socket
        )

      assert updated.assigns.form.source.errors[:technical_details]
      assert updated.assigns.technical_details_raw == "[1, 2, 3]"
    end

    test "validate with whitespace-only input is treated as an empty object", %{
      board: board,
      column: column
    } do
      socket = td_socket(board, column, %Tasks.Task{column_id: column.id})

      {:noreply, updated} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "T", "technical_details" => "   "}},
          socket
        )

      refute updated.assigns.form.source.errors[:technical_details]
      assert Ecto.Changeset.get_field(updated.assigns.form.source, :technical_details) == %{}
    end

    test "save with a valid JSON object persists the map", %{board: board, column: column} do
      task = task_fixture(column, %{title: "Persist"})
      socket = td_socket(board, column, task)

      {:noreply, _updated} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"title" => "Persist", "technical_details" => ~s({"env": "prod"})}},
          socket
        )

      assert Kanban.Repo.get!(Tasks.Task, task.id).technical_details == %{"env" => "prod"}
    end

    test "save with an empty textarea persists an empty object", %{board: board, column: column} do
      task = task_fixture(column, %{title: "Empty", technical_details: %{"old" => "x"}})
      socket = td_socket(board, column, task)

      {:noreply, _updated} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"title" => "Empty", "technical_details" => ""}},
          socket
        )

      assert Kanban.Repo.get!(Tasks.Task, task.id).technical_details == %{}
    end

    test "save with invalid JSON surfaces an error and does not persist", %{
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Keep", technical_details: %{"keep" => "me"}})
      socket = td_socket(board, column, task)

      {:noreply, updated} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"title" => "Keep", "technical_details" => "{bad"}},
          socket
        )

      assert updated.assigns.form.source.errors[:technical_details]
      assert updated.assigns.technical_details_raw == "{bad"
      assert Kanban.Repo.get!(Tasks.Task, task.id).technical_details == %{"keep" => "me"}
    end
  end

  describe "handle_event save modify-access authorization (D110)" do
    test "rejects save on edit when the user is a read-only board member" do
      owner = user_fixture()
      reader = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Original Title"})
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: reader},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => %{"title" => "Hacked Title"}}, socket)

      assert updated_socket.assigns.flash["error"] =~ "permission to modify"
      # Task is unchanged.
      assert Kanban.Repo.get!(Tasks.Task, task.id).title == "Original Title"
    end

    test "rejects save on edit when the user is not a board member" do
      owner = user_fixture()
      stranger = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Original Title"})

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: stranger},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => %{"title" => "Hacked Title"}}, socket)

      assert updated_socket.assigns.flash["error"] =~ "permission to modify"
      assert Kanban.Repo.get!(Tasks.Task, task.id).title == "Original Title"
    end

    test "rejects new-task save when the user is a read-only board member" do
      owner = user_fixture()
      reader = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "To Do"})
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: reader},
            task: %Tasks.Task{column_id: column.id},
            board: board,
            action: :new_task,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, updated_socket} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"title" => "Sneaky New Task", "column_id" => column.id}},
          socket
        )

      assert updated_socket.assigns.flash["error"] =~ "permission to modify"
      assert Kanban.Repo.get_by(Tasks.Task, title: "Sneaky New Task") == nil
    end

    test "accepts save on edit when the user is a modify board member" do
      owner = user_fixture()
      editor = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Original Title"})
      Kanban.Boards.add_user_to_board(board, editor, :modify, owner)

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: editor},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, _updated_socket} =
        FormComponent.handle_event(
          "save",
          %{"task" => %{"title" => "Edited By Modifier"}},
          socket
        )

      assert Kanban.Repo.get!(Tasks.Task, task.id).title == "Edited By Modifier"
    end

    test "rejects save when a non-member views a public read-only board" do
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Public Read-Only Task"})

      # A public read-only board grants READ to any authenticated user, but a
      # non-member has nil access and must not be able to persist a save (D110).
      viewer = user_fixture()

      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: viewer},
            task: task,
            board: board,
            action: :edit_task,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      socket = Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))

      {:noreply, updated_socket} =
        FormComponent.handle_event("save", %{"task" => %{"title" => "Hacked Title"}}, socket)

      assert updated_socket.assigns.flash["error"] =~ "permission to modify"
      assert Kanban.Repo.get!(Tasks.Task, task.id).title == "Public Read-Only Task"
    end
  end

  describe "behaviour_test_matrix editor (W1919)" do
    # A persisted matrix must cover all seven categories (W1917), so fixtures
    # that save start from a complete one.
    defp matrix_rows do
      BehaviourTestRow.categories()
      |> Enum.with_index()
      |> Enum.map(fn {category, index} ->
        %{
          "category" => category,
          "behaviour" => "claims an open task",
          "test_name" => "claims an open task",
          "type" => "unit",
          "status" => "planned",
          "position" => index
        }
      end)
    end

    defp form_socket(user, board, column, task, action) do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: user},
            task: task,
            board: board,
            action: action,
            column_id: column.id,
            patch: "/boards/#{board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end

    test "add-behaviour-test-row appends an empty row" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      socket = form_socket(user, board, column, %Tasks.Task{column_id: column.id}, :new_task)

      {:noreply, updated} =
        FormComponent.handle_event("add-behaviour-test-row", %{}, socket)

      rows = Ecto.Changeset.get_field(updated.assigns.form.source, :behaviour_test_matrix)

      assert length(rows) == 1
      assert hd(rows).position == 0
      assert hd(rows).category == nil
    end

    test "add-behaviour-test-row positions each new row after the last" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      socket = form_socket(user, board, column, %Tasks.Task{column_id: column.id}, :new_task)

      {:noreply, once} = FormComponent.handle_event("add-behaviour-test-row", %{}, socket)
      {:noreply, twice} = FormComponent.handle_event("add-behaviour-test-row", %{}, once)

      rows = Ecto.Changeset.get_field(twice.assigns.form.source, :behaviour_test_matrix)

      assert Enum.map(rows, & &1.position) == [0, 1]
    end

    test "remove-behaviour-test-row deletes the row at the given index" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      task = task_fixture(column, %{title: "Matrix task", behaviour_test_matrix: matrix_rows()})
      socket = form_socket(user, board, column, task, :edit_task)

      {:noreply, updated} =
        FormComponent.handle_event("remove-behaviour-test-row", %{"index" => "0"}, socket)

      rows = Ecto.Changeset.get_field(updated.assigns.form.source, :behaviour_test_matrix)

      assert length(rows) == 6
      assert hd(rows).category == "Boundary"
    end

    test "saving persists the matrix rows from inputs_for params" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      socket = form_socket(user, board, column, %Tasks.Task{column_id: column.id}, :new_task)

      # inputs_for submits a numeric-keyed map, which ParamNormalizer converts
      # back into an ordered list — this exercises that registration.
      indexed_rows =
        matrix_rows()
        |> Enum.with_index()
        |> Map.new(fn {row, index} -> {to_string(index), row} end)

      task_params = %{
        "title" => "Matrix Save Task",
        "behaviour_test_matrix" => indexed_rows
      }

      {:noreply, _updated} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      created = Kanban.Repo.get_by(Tasks.Task, title: "Matrix Save Task")

      assert created
      assert length(created.behaviour_test_matrix) == 7

      assert Enum.map(created.behaviour_test_matrix, & &1.category) ==
               BehaviourTestRow.categories()
    end

    test "saving an incomplete matrix surfaces the completeness error on the form" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      socket = form_socket(user, board, column, %Tasks.Task{column_id: column.id}, :new_task)

      partial = %{"0" => matrix_rows() |> hd()}

      task_params = %{
        "title" => "Incomplete Matrix Task",
        "behaviour_test_matrix" => partial
      }

      {:noreply, updated} =
        FormComponent.handle_event("save", %{"task" => task_params}, socket)

      refute Kanban.Repo.get_by(Tasks.Task, title: "Incomplete Matrix Task")

      assert {message, _opts} =
               updated.assigns.form.source.errors[:behaviour_test_matrix]

      assert message =~ "must include at least one row for every category"
    end

    test "the section renders only when the board enables the field" do
      user = user_fixture()
      column = column_fixture(board_fixture(user))

      task =
        task_fixture(column, %{title: "Matrix render", behaviour_test_matrix: matrix_rows()})

      hidden_board = board_fixture(user, %{field_visibility: %{"key_files" => true}})

      visible_board =
        board_fixture(user, %{field_visibility: %{"behaviour_test_matrix" => true}})

      render_form = fn board ->
        render_component(FormComponent,
          id: "form-#{board.id}",
          title: "Edit Task",
          action: :edit_task,
          board: board,
          task: task,
          column_id: nil,
          current_scope: user_scope_fixture(user),
          patch: "/boards/#{board.id}"
        )
      end

      hidden_html = render_form.(hidden_board)
      visible_html = render_form.(visible_board)

      refute hidden_html =~ "add-behaviour-test-row"
      assert visible_html =~ "add-behaviour-test-row"
      assert visible_html =~ "remove-behaviour-test-row"
      # Category and Status render as selects carrying the canonical values.
      assert visible_html =~ "Contract / serialization"
      assert visible_html =~ "not_applicable"
    end
  end

  describe "label picker (W2234)" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      scope = user_scope_fixture(user)
      frontend = Kanban.LabelsFixtures.label_fixture(board, %{name: "Frontend", color: :blue})
      backend = Kanban.LabelsFixtures.label_fixture(board, %{name: "Backend", color: :red})

      other_board = board_fixture(user_fixture())
      foreign = Kanban.LabelsFixtures.label_fixture(other_board, %{name: "Foreign label"})

      %{
        user: user,
        board: board,
        column: column,
        scope: scope,
        frontend: frontend,
        backend: backend,
        foreign: foreign
      }
    end

    defp render_form(ctx, task, action) do
      render_component(FormComponent,
        id: if(action == :edit_task, do: "edit-#{task.id}", else: :new),
        title: "Task",
        action: action,
        board: ctx.board,
        task: task,
        column_id: if(action == :new_task, do: ctx.column.id),
        current_scope: ctx.scope,
        patch: "/boards/#{ctx.board.id}"
      )
    end

    defp form_socket(ctx, task, action) do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: ctx.scope,
            task: task,
            board: ctx.board,
            action: action,
            column_id: if(action == :new_task, do: ctx.column.id),
            patch: "/boards/#{ctx.board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end

    defp save(socket, params) do
      {:noreply, socket} = FormComponent.handle_event("save", %{"task" => params}, socket)
      socket
    end

    defp label_ids(ctx, task), do: Kanban.Labels.list_task_label_ids(ctx.scope, task)

    defp checked_ids(html) do
      ~r/name="task\[label_ids\]\[\]" value="(\d+)"\s+checked/
      |> Regex.scan(html, capture: :all_but_first)
      |> Enum.map(fn [id] -> String.to_integer(id) end)
      |> Enum.sort()
    end

    test "shows a picker with only the current board's labels", ctx do
      html = render_form(ctx, %Tasks.Task{column_id: ctx.column.id}, :new_task)

      assert html =~ "data-label-picker"
      assert html =~ "Frontend"
      assert html =~ "Backend"
      refute html =~ "Foreign label"
      assert html =~ ~s(name="task[label_ids][]" value="")
      assert checked_ids(html) == []
    end

    test "a board with no labels shows the empty state and posts no label ids", ctx do
      board = board_fixture(ctx.user)
      column = column_fixture(board)

      html =
        render_form(
          %{ctx | board: board, column: column},
          %Tasks.Task{column_id: column.id},
          :new_task
        )

      assert html =~ "This board has no labels yet."
      refute html =~ "task[label_ids][]"
    end

    test "refresh_labels reloads the options and drops a deleted label from the selection",
         ctx do
      task = task_fixture(ctx.column, %{title: "Open form"})
      {:ok, _} = Kanban.Labels.set_task_labels(ctx.scope, task, [ctx.frontend.id, ctx.backend.id])
      socket = form_socket(ctx, task, :edit_task)

      {:ok, _} = Kanban.Labels.delete_label(ctx.scope, ctx.backend)
      {:ok, _} = Kanban.Labels.update_label(ctx.scope, ctx.frontend, %{name: "Frontend v2"})
      {:ok, refreshed} = FormComponent.update(%{refresh_labels: true}, socket)

      assert Enum.map(refreshed.assigns.label_options, & &1.name) == ["Frontend v2"]
      assert refreshed.assigns.selected_label_ids == [ctx.frontend.id]
      assert refreshed.assigns.initial_label_ids == [ctx.frontend.id]
      assert refreshed.assigns.form == socket.assigns.form
    end

    test "selecting two labels and saving persists them; reopening shows them checked", ctx do
      task = task_fixture(ctx.column, %{title: "Labelled"})
      ids = [ctx.frontend.id, ctx.backend.id]

      ctx
      |> form_socket(task, :edit_task)
      |> save(%{"title" => "Labelled", "label_ids" => ["" | Enum.map(ids, &to_string/1)]})

      assert label_ids(ctx, task) == Enum.sort(ids)

      reopened = Tasks.get_task!(task.id)
      assert checked_ids(render_form(ctx, reopened, :edit_task)) == Enum.sort(ids)
    end

    test "creating a task with labels persists them", ctx do
      ctx
      |> form_socket(%Tasks.Task{column_id: ctx.column.id}, :new_task)
      |> save(%{
        "title" => "Fresh labelled task",
        "label_ids" => ["", to_string(ctx.frontend.id)]
      })

      created = Kanban.Repo.get_by!(Tasks.Task, title: "Fresh labelled task")
      assert label_ids(ctx, created) == [ctx.frontend.id]
    end

    test "unchecking every label clears them", ctx do
      task = task_fixture(ctx.column, %{title: "Clear me"})
      {:ok, _} = Kanban.Labels.set_task_labels(ctx.scope, task, [ctx.frontend.id])

      ctx |> form_socket(task, :edit_task) |> save(%{"title" => "Clear me", "label_ids" => [""]})

      assert label_ids(ctx, task) == []
    end

    test "a save without label_ids leaves the labels untouched", ctx do
      task = task_fixture(ctx.column, %{title: "Keep"})
      {:ok, _} = Kanban.Labels.set_task_labels(ctx.scope, task, [ctx.backend.id])

      ctx |> form_socket(task, :edit_task) |> save(%{"title" => "Kept"})

      assert Tasks.get_task!(task.id).title == "Kept"
      assert label_ids(ctx, task) == [ctx.backend.id]
    end

    test "a label id from another board rejects the save and changes nothing", ctx do
      task = task_fixture(ctx.column, %{title: "Original"})

      socket =
        ctx
        |> form_socket(task, :edit_task)
        |> save(%{
          "title" => "Hijacked",
          "label_ids" => ["", to_string(ctx.frontend.id), to_string(ctx.foreign.id)]
        })

      assert socket.assigns.error_message == "Security error: Invalid label"
      assert Tasks.get_task!(task.id).title == "Original"
      assert label_ids(ctx, task) == []

      owner_scope = Kanban.Accounts.Scope.for_user(ctx.user)
      assert Kanban.Labels.list_task_label_ids(owner_scope, task) == []
    end

    test "a label deleted while the form was open is dropped and reported", ctx do
      task = task_fixture(ctx.column, %{title: "Race"})
      socket = form_socket(ctx, task, :edit_task)

      {:ok, _} = Kanban.Labels.delete_label(ctx.scope, ctx.backend)

      socket =
        save(socket, %{
          "title" => "Race",
          "label_ids" => ["", to_string(ctx.frontend.id), to_string(ctx.backend.id)]
        })

      assert label_ids(ctx, task) == [ctx.frontend.id]
      assert socket.assigns.flash["error"] =~ "deleted"
    end

    test "validate keeps the checked labels across re-renders", ctx do
      task = task_fixture(ctx.column, %{title: "Validate"})
      socket = form_socket(ctx, task, :edit_task)

      {:noreply, socket} =
        FormComponent.handle_event(
          "validate",
          %{"task" => %{"title" => "Validate", "label_ids" => ["", to_string(ctx.backend.id)]}},
          socket
        )

      assert socket.assigns.selected_label_ids == [ctx.backend.id]

      {:noreply, socket} =
        FormComponent.handle_event("validate", %{"task" => %{"title" => "Validate 2"}}, socket)

      assert socket.assigns.selected_label_ids == [ctx.backend.id]
    end

    test "a read-only member cannot save labels through the form", ctx do
      reader = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.user)
      task = task_fixture(ctx.column, %{title: "Read only"})

      ctx
      |> Map.put(:scope, user_scope_fixture(reader))
      |> form_socket(task, :edit_task)
      |> save(%{"title" => "Read only", "label_ids" => ["", to_string(ctx.frontend.id)]})

      assert label_ids(ctx, task) == []
    end
  end

  describe "crafted row indexes (D384)" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Stored title",
          pitfalls: ["First pitfall", "Second pitfall"],
          testing_strategy: %{"unit_tests" => ["First unit test", "Second unit test"]},
          key_files: [
            %{file_path: "lib/first.ex", note: "First", position: 0},
            %{file_path: "lib/second.ex", note: "Second", position: 1}
          ],
          verification_steps: [
            %{step_type: "command", step_text: "mix test", expected_result: "Pass", position: 0},
            %{step_type: "manual", step_text: "Check UI", expected_result: "Fine", position: 1}
          ],
          behaviour_test_matrix: matrix_rows()
        })

      socket = form_socket(user, board, column, task, :edit_task)

      # Unsaved edit typed into the form (phx-change="validate").
      {:noreply, socket} =
        FormComponent.handle_event("validate", %{"task" => %{"title" => "Typed title"}}, socket)

      %{socket: socket}
    end

    @crafted_indexes ["abc", "1abc", "1.5", "-1", "10001", "99999999999999999999", "", nil, -1]

    defp rows(socket, field), do: Ecto.Changeset.get_field(socket.assigns.form.source, field)

    test "crafted remove-* indexes change nothing and do not crash", %{socket: socket} do
      for event <- ~w[remove-key-file remove-verification-step remove-behaviour-test-row],
          params <- [%{} | Enum.map(@crafted_indexes, &%{"index" => &1})] do
        assert {:noreply, ^socket} = FormComponent.handle_event(event, params, socket),
               "#{event} with #{inspect(params)} changed the form"
      end

      assert rows(socket, :title) == "Typed title"
      assert length(rows(socket, :key_files)) == 2
      assert length(rows(socket, :verification_steps)) == 2
      assert length(rows(socket, :behaviour_test_matrix)) == 7
    end

    test "a valid index still removes exactly that row", %{socket: socket} do
      {:noreply, updated} =
        FormComponent.handle_event("remove-key-file", %{"index" => "1"}, socket)

      assert updated |> rows(:key_files) |> Enum.map(& &1.file_path) == ["lib/first.ex"]
      assert rows(updated, :title) == "Typed title"

      {:noreply, updated} =
        FormComponent.handle_event("remove-verification-step", %{"index" => "0"}, socket)

      assert updated |> rows(:verification_steps) |> Enum.map(& &1.step_text) == ["Check UI"]

      {:noreply, updated} =
        FormComponent.handle_event("remove-behaviour-test-row", %{"index" => "6"}, socket)

      assert updated |> rows(:behaviour_test_matrix) |> Enum.map(& &1.category) ==
               Enum.take(BehaviourTestRow.categories(), 6)

      # Past the end of the list is a valid index that names no row.
      {:noreply, updated} =
        FormComponent.handle_event("remove-key-file", %{"index" => "5"}, socket)

      assert length(rows(updated, :key_files)) == 2
    end

    test "field_events remove-* ignore a non-numeric index", %{socket: socket} do
      for event <- ~w[remove-pitfall remove-unit-test],
          params <- [%{} | Enum.map(@crafted_indexes, &%{"index" => &1})] do
        assert {:noreply, ^socket} = FormComponent.handle_event(event, params, socket),
               "#{event} with #{inspect(params)} changed the form"
      end

      {:noreply, updated} =
        FormComponent.handle_event("remove-pitfall", %{"index" => "0"}, socket)

      assert rows(updated, :pitfalls) == ["Second pitfall"]

      {:noreply, updated} =
        FormComponent.handle_event("remove-unit-test", %{"index" => "1"}, socket)

      assert rows(updated, :testing_strategy)["unit_tests"] == ["First unit test"]
    end
  end

  describe "crafted row indexes in the live edit form (D384)" do
    setup :register_and_log_in_user

    test "a crafted remove event or indexed map leaves the form alive with its rows",
         %{conn: conn, user: user} do
      board =
        user
        |> board_fixture()
        |> Ecto.Changeset.change(field_visibility: %{"key_files" => true})
        |> Kanban.Repo.update!()

      column = column_fixture(board, %{name: "To Do"})

      task =
        task_fixture(column, %{
          title: "Stored title",
          key_files: [
            %{file_path: "lib/first.ex", note: "First", position: 0},
            %{file_path: "lib/second.ex", note: "Second", position: 1}
          ]
        })

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")
      remove_first = ~s(#task-form button[phx-click="remove-key-file"][phx-value-index="0"])

      for index <- ["abc", "-1"] do
        view |> element(remove_first) |> render_click(%{"index" => index})
      end

      assert Process.alive?(view.pid)
      html = render(view)
      assert html =~ "lib/first.ex"
      assert html =~ "lib/second.ex"

      view
      |> element("#task-form")
      |> render_change(%{
        "task" => %{
          "title" => "Typed title",
          "key_files" => %{"x" => %{"file_path" => "lib/x.ex"}, "0" => "not a row"}
        }
      })

      assert Process.alive?(view.pid)
      assert render(view) =~ "Typed title"
    end
  end

  describe "staged attachments in the task form (W2514)" do
    setup :register_and_log_in_user

    setup do
      previous = Application.get_env(:kanban, Kanban.Attachments.Limits)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:kanban, Kanban.Attachments.Limits, previous),
          else: Application.delete_env(:kanban, Kanban.Attachments.Limits)
      end)

      :ok
    end

    defp open_new_task(conn, board, column) do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")
      view
    end

    defp stage_files(view, files) do
      input = file_input(view, "#task-form", :task_attachments, files)
      for %{name: name} <- files, do: render_upload(input, name)
      input
    end

    defp submit_task(view, params) do
      view |> element("#task-form") |> render_submit(%{"task" => params})
    end

    defp notes_file, do: %{name: "notes.txt", content: "hello", type: "text/plain"}
    defp log_file, do: %{name: "trace.csv", content: "a,b\n1,2\n", type: "text/csv"}
    defp attachments, do: Kanban.Repo.all(Kanban.Attachments.TaskAttachment)

    test "creating a task with a staged file stores the attachment on the new task",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      view = open_new_task(conn, board, column)

      assert has_element?(
               view,
               "#task-form #task-attachments label[phx-drop-target]",
               "Attach files"
             )

      assert has_element?(view, ~s(#task-form #task-attachments input[type="file"]))

      stage_files(view, [notes_file(), log_file()])
      assert has_element?(view, "#task-attachments progress")
      submit_task(view, %{"title" => "Has files", "column_id" => column.id})

      task = Kanban.Repo.get_by!(Tasks.Task, title: "Has files")
      stored = attachments()
      assert stored |> Enum.map(& &1.filename) |> Enum.sort() == ["notes.txt", "trace.csv"]
      assert Enum.all?(stored, &(&1.task_id == task.id and is_nil(&1.comment_id)))
      assert render(view) =~ "Task created successfully"
    end

    test "a staged file over the size limit shows the translated error and is not stored",
         %{conn: conn, user: user} do
      Application.put_env(:kanban, Kanban.Attachments.Limits, max_file_bytes: 16)
      board = board_fixture(user)
      column = column_fixture(board)
      view = open_new_task(conn, board, column)

      input =
        file_input(view, "#task-form", :task_attachments, [
          %{name: "big.txt", content: String.duplicate("a", 17), type: "text/plain"}
        ])

      assert {:error, [[_ref, :too_large]]} = render_upload(input, "big.txt")

      assert view |> element("#task-attachments") |> render() =~
               KanbanWeb.TaskLive.AttachmentUploads.error_message(:too_large)

      submit_task(view, %{"title" => "Too big", "column_id" => column.id})
      assert Kanban.Repo.get_by(Tasks.Task, title: "Too big")
      assert attachments() == []
    end

    test "keeps the created task and flashes the failed file names when storing fails",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      view = open_new_task(conn, board, column)

      # The browser calls it a PNG; Goal A's context reads the bytes and refuses it.
      stage_files(view, [
        notes_file(),
        %{name: "fake.png", content: "not a png", type: "image/png"}
      ])

      submit_task(view, %{"title" => "Partly stored", "column_id" => column.id})

      task = Kanban.Repo.get_by!(Tasks.Task, title: "Partly stored")
      assert [%{filename: "notes.txt", task_id: task_id}] = attachments()
      assert task_id == task.id

      html = render(view)
      assert html =~ "Task created successfully"
      assert html =~ "Could not upload fake.png"
      assert html =~ KanbanWeb.TaskLive.AttachmentUploads.error_message(:type_mismatch)
    end

    test "a task that fails validation stores nothing and keeps the staged files",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      view = open_new_task(conn, board, column)

      stage_files(view, [notes_file()])
      submit_task(view, %{"title" => "", "column_id" => column.id})

      assert attachments() == []
      assert has_element?(view, "#task-attachments li", "notes.txt")

      submit_task(view, %{"title" => "Second try", "column_id" => column.id})
      task = Kanban.Repo.get_by!(Tasks.Task, title: "Second try")
      assert [%{filename: "notes.txt", task_id: task_id}] = attachments()
      assert task_id == task.id
    end

    test "a task refused by the WIP limit stores nothing and keeps the staged files",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 1})
      task_fixture(column)
      view = open_new_task(conn, board, column)

      stage_files(view, [notes_file()])
      submit_task(view, %{"title" => "Over the limit", "column_id" => column.id})

      refute Kanban.Repo.get_by(Tasks.Task, title: "Over the limit")
      assert attachments() == []
      assert has_element?(view, "#task-attachments li", "notes.txt")
    end

    test "creating a task with no staged files behaves as before",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      view = open_new_task(conn, board, column)

      submit_task(view, %{"title" => "No files", "column_id" => column.id})

      assert Kanban.Repo.get_by(Tasks.Task, title: "No files")
      assert attachments() == []
      html = render(view)
      assert html =~ "Task created successfully"
      refute html =~ "Could not upload"
    end

    test "a new goal can stage files too", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/goals/new")

      assert has_element?(view, ~s(#task-form #task-attachments input[type="file"]))
      stage_files(view, [notes_file()])
      submit_task(view, %{"title" => "Goal with a file", "column_id" => column.id})

      goal = Kanban.Repo.get_by!(Tasks.Task, title: "Goal with a file")
      assert goal.type == :goal
      assert [%{filename: "notes.txt", task_id: task_id}] = attachments()
      assert task_id == goal.id
    end

    test "cancelling a staged file removes it before save", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      view = open_new_task(conn, board, column)

      stage_files(view, [notes_file()])
      assert has_element?(view, "#task-attachments li", "notes.txt")

      view
      |> element(~s(#task-attachments button[phx-click="cancel-attachment"]))
      |> render_click()

      refute has_element?(view, "#task-attachments li", "notes.txt")

      submit_task(view, %{"title" => "Cancelled file", "column_id" => column.id})
      assert Kanban.Repo.get_by(Tasks.Task, title: "Cancelled file")
      assert attachments() == []
    end

    test "the edit form mounts AttachmentsComponent outside the task form",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      task = board |> column_fixture() |> task_fixture()
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      section = "#" <> KanbanWeb.TaskLive.AttachmentsComponent.dom_id(:form, task.id)
      assert has_element?(view, section)
      refute has_element?(view, "#task-form " <> section)
      refute has_element?(view, "#task-form #task-attachments")
      refute has_element?(view, "#task-form form")

      refute has_element?(
               view,
               "#" <> KanbanWeb.TaskLive.AttachmentsComponent.dom_id(:view, task.id)
             )

      assert has_element?(view, section <> ~s( input[type="file"]))

      input = file_input(view, section <> "-upload-form", :files, [notes_file()])
      render_upload(input, "notes.txt")
      view |> element(section <> "-upload-form") |> render_submit()

      assert [%{filename: "notes.txt", task_id: task_id}] = attachments()
      assert task_id == task.id
    end

    test "a free board shows the inline LockedFeature and no file input in the new task form",
         %{conn: conn, user: user} do
      Kanban.PlansHelpers.enforce_plans()
      board = board_fixture(user)
      column = column_fixture(board)
      view = open_new_task(conn, board, column)

      assert has_element?(
               view,
               ~s(#task-form #task-attachments [data-locked-feature="attachments"][data-variant="inline"])
             )

      refute has_element?(view, ~s(#task-form input[type="file"]))
    end
  end
end
